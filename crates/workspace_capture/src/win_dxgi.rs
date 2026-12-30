use crate::win_gdi::{GdiCapturer, change_windows_display_resolution, enumerate_windows_displays};
use crate::{
    CaptureError, CapturedFrame, DisplayMonitor, ScreenCapturer, fnv1a_frame_hash, now_timestamp_us,
};
use std::time::Instant;
use windows::Win32::Graphics::Direct3D::{D3D_DRIVER_TYPE_HARDWARE, D3D_FEATURE_LEVEL_11_0};
use windows::Win32::Graphics::Direct3D11::{
    D3D11_CPU_ACCESS_READ, D3D11_CREATE_DEVICE_BGRA_SUPPORT, D3D11_MAP_READ,
    D3D11_MAPPED_SUBRESOURCE, D3D11_SDK_VERSION, D3D11_TEXTURE2D_DESC, D3D11_USAGE_STAGING,
    D3D11CreateDevice, ID3D11Device, ID3D11DeviceContext, ID3D11Texture2D,
};
use windows::Win32::Graphics::Dxgi::{
    DXGI_ERROR_WAIT_TIMEOUT, DXGI_OUTDUPL_FRAME_INFO, IDXGIDevice, IDXGIOutput1,
    IDXGIOutputDuplication, IDXGIResource,
};
use windows::core::Interface;

pub struct DxgiCapturer {
    display_index: u32,
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    duplication: IDXGIOutputDuplication,
    staging: Option<ID3D11Texture2D>,
    width: u32,
    height: u32,
    last_hash: Option<u64>,
}

impl DxgiCapturer {
    pub fn new(display_index: u32) -> Result<Self, CaptureError> {
        unsafe {
            let mut device = None;
            let mut context = None;
            let levels = [D3D_FEATURE_LEVEL_11_0];
            D3D11CreateDevice(
                None,
                D3D_DRIVER_TYPE_HARDWARE,
                None,
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                Some(&levels),
                D3D11_SDK_VERSION,
                Some(&mut device),
                None,
                Some(&mut context),
            )
            .map_err(|e| CaptureError::Platform(format!("D3D11CreateDevice: {e}")))?;

            let device =
                device.ok_or_else(|| CaptureError::Platform("missing D3D11 device".into()))?;
            let context =
                context.ok_or_else(|| CaptureError::Platform("missing D3D11 context".into()))?;
            let dxgi_dev: IDXGIDevice = device
                .cast()
                .map_err(|e| CaptureError::Platform(format!("IDXGIDevice cast: {e}")))?;
            let adapter = dxgi_dev
                .GetAdapter()
                .map_err(|e| CaptureError::Platform(format!("GetAdapter: {e}")))?;
            let output = adapter
                .EnumOutputs(display_index)
                .map_err(|_| CaptureError::InvalidDisplay(display_index))?;
            let output1: IDXGIOutput1 = output
                .cast()
                .map_err(|e| CaptureError::Platform(format!("IDXGIOutput1 cast: {e}")))?;
            let duplication = output1
                .DuplicateOutput(&device)
                .map_err(|e| CaptureError::Platform(format!("DuplicateOutput: {e}")))?;

            let desc = duplication.GetDesc();
            let width = desc.ModeDesc.Width;
            let height = desc.ModeDesc.Height;

            Ok(Self {
                display_index,
                device,
                context,
                duplication,
                staging: None,
                width,
                height,
                last_hash: None,
            })
        }
    }

    fn ensure_staging(&mut self, tex: &ID3D11Texture2D) -> Result<ID3D11Texture2D, CaptureError> {
        if let Some(ref s) = self.staging {
            return Ok(s.clone());
        }
        unsafe {
            let mut desc = D3D11_TEXTURE2D_DESC::default();
            tex.GetDesc(&mut desc);
            desc.Usage = D3D11_USAGE_STAGING;
            desc.BindFlags = 0;
            desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ.0 as u32;
            desc.MiscFlags = 0;
            let mut staging = None;
            self.device
                .CreateTexture2D(&desc, None, Some(&mut staging))
                .map_err(|e| CaptureError::Platform(format!("CreateTexture2D: {e}")))?;
            let staging =
                staging.ok_or_else(|| CaptureError::Platform("missing staging tex".into()))?;
            self.staging = Some(staging.clone());
            Ok(staging)
        }
    }
}

impl ScreenCapturer for DxgiCapturer {
    fn enumerate_displays(&self) -> Result<Vec<DisplayMonitor>, CaptureError> {
        enumerate_windows_displays()
    }

    fn select_display(&mut self, index: u32) -> Result<(), CaptureError> {
        let new_cap = Self::new(index)?;
        *self = new_cap;
        Ok(())
    }

    fn capture_next(&mut self, timeout_ms: u32) -> Result<CapturedFrame, CaptureError> {
        unsafe {
            let mut frame_info = DXGI_OUTDUPL_FRAME_INFO::default();
            let mut resource: Option<IDXGIResource> = None;
            let res = self
                .duplication
                .AcquireNextFrame(timeout_ms, &mut frame_info, &mut resource);
            if let Err(e) = res {
                if e.code() == DXGI_ERROR_WAIT_TIMEOUT {
                    return Err(CaptureError::Timeout);
                }
                return Err(CaptureError::Platform(format!("AcquireNextFrame: {e}")));
            }
            let resource = match resource {
                Some(r) => r,
                None => {
                    let _ = self.duplication.ReleaseFrame();
                    return Err(CaptureError::Timeout);
                }
            };
            let tex: ID3D11Texture2D = match resource.cast() {
                Ok(t) => t,
                Err(e) => {
                    let _ = self.duplication.ReleaseFrame();
                    return Err(CaptureError::Platform(format!("tex cast: {e}")));
                }
            };
            let staging = match self.ensure_staging(&tex) {
                Ok(s) => s,
                Err(e) => {
                    let _ = self.duplication.ReleaseFrame();
                    return Err(e);
                }
            };
            self.context.CopyResource(&staging, &tex);
            let _ = self.duplication.ReleaseFrame();

            let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
            self.context
                .Map(&staging, 0, D3D11_MAP_READ, 0, Some(&mut mapped))
                .map_err(|e| CaptureError::Platform(format!("Map staging: {e}")))?;

            let dst_stride = self.width * 4;
            let mut bgra = vec![0u8; (dst_stride * self.height) as usize];
            let src_ptr = mapped.pData as *const u8;
            let src_stride = mapped.RowPitch as usize;
            for row in 0..(self.height as usize) {
                let src_row =
                    std::slice::from_raw_parts(src_ptr.add(row * src_stride), dst_stride as usize);
                let dst_off = row * (dst_stride as usize);
                bgra[dst_off..dst_off + dst_stride as usize].copy_from_slice(src_row);
            }
            self.context.Unmap(&staging, 0);

            let hash = fnv1a_frame_hash(&bgra);
            let changed = self.last_hash != Some(hash);
            self.last_hash = Some(hash);

            Ok(CapturedFrame {
                width: self.width,
                height: self.height,
                stride: dst_stride,
                bgra,
                timestamp_us: now_timestamp_us(),
                display_index: self.display_index,
                changed,
            })
        }
    }

    fn backend_name(&self) -> &'static str {
        "win_dxgi"
    }

    fn set_resolution(
        &mut self,
        width: u32,
        height: u32,
    ) -> Result<Option<(u32, u32)>, CaptureError> {
        let displays = enumerate_windows_displays()?;
        let mon = displays
            .get(self.display_index as usize)
            .ok_or(CaptureError::InvalidDisplay(self.display_index))?;
        let prev = change_windows_display_resolution(&mon.name, width, height)?;
        *self = Self::new(self.display_index)?;
        Ok(Some(prev))
    }
}

/// Attempts DXGI Desktop Duplication first and falls back automatically to GDI
/// (for Windows 7, UAC/Winlogon desktops, or DXGI access-lost transitions).
pub struct AutoWindowsCapturer {
    display_index: u32,
    dxgi: Option<DxgiCapturer>,
    gdi: GdiCapturer,
    last_dxgi_retry: Instant,
}

impl AutoWindowsCapturer {
    pub fn new(display_index: u32) -> Self {
        let dxgi = DxgiCapturer::new(display_index).ok();
        Self {
            display_index,
            dxgi,
            gdi: GdiCapturer::new(display_index),
            last_dxgi_retry: Instant::now(),
        }
    }
}

impl ScreenCapturer for AutoWindowsCapturer {
    fn enumerate_displays(&self) -> Result<Vec<DisplayMonitor>, CaptureError> {
        enumerate_windows_displays()
    }

    fn select_display(&mut self, index: u32) -> Result<(), CaptureError> {
        self.display_index = index;
        self.gdi.select_display(index)?;
        self.dxgi = DxgiCapturer::new(index).ok();
        self.last_dxgi_retry = Instant::now();
        Ok(())
    }

    fn capture_next(&mut self, timeout_ms: u32) -> Result<CapturedFrame, CaptureError> {
        if let Some(ref mut dxgi) = self.dxgi {
            match dxgi.capture_next(timeout_ms) {
                Ok(frame) => return Ok(frame),
                Err(CaptureError::Timeout) => return Err(CaptureError::Timeout),
                Err(_) => {
                    self.dxgi = None;
                    self.last_dxgi_retry = Instant::now();
                }
            }
        } else if self.last_dxgi_retry.elapsed().as_secs() >= 5 {
            self.last_dxgi_retry = Instant::now();
            self.dxgi = DxgiCapturer::new(self.display_index).ok();
        }
        self.gdi.capture_next(timeout_ms)
    }

    fn backend_name(&self) -> &'static str {
        if self.dxgi.is_some() {
            "win_dxgi"
        } else {
            "win_gdi"
        }
    }

    fn set_resolution(
        &mut self,
        width: u32,
        height: u32,
    ) -> Result<Option<(u32, u32)>, CaptureError> {
        let displays = enumerate_windows_displays()?;
        let mon = displays
            .get(self.display_index as usize)
            .ok_or(CaptureError::InvalidDisplay(self.display_index))?;
        let prev = change_windows_display_resolution(&mon.name, width, height)?;
        self.gdi.select_display(self.display_index).ok();
        self.dxgi = DxgiCapturer::new(self.display_index).ok();
        self.last_dxgi_retry = Instant::now();
        Ok(Some(prev))
    }
}
