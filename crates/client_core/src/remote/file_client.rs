//! Viewer-side File Transfer streaming over `Channel::FileTransfer` (64 KiB chunks).

use std::collections::{HashMap, HashSet, VecDeque};
use std::fs::{File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::mpsc;
use workspace_proto::{
    Channel, FileChunkHeader, FileControlMsg, MAX_FILE_CHUNK_BYTES, decode_file_chunk,
    encode_file_chunk,
};

const PROGRESS_MIN_INTERVAL: Duration = Duration::from_millis(100);
const PROGRESS_MIN_BYTES: u64 = 1024 * 1024;

#[derive(Debug, Clone, serde::Serialize)]
pub struct BridgeEvent {
    pub target: String,
    pub kind: String,
    pub data: serde_json::Value,
}

pub fn push_event(
    events: &Arc<Mutex<VecDeque<BridgeEvent>>>,
    target: &str,
    kind: &str,
    data: serde_json::Value,
) {
    if let Ok(mut q) = events.lock() {
        if q.len() >= 512 {
            q.pop_front();
        }
        q.push_back(BridgeEvent {
            target: target.to_string(),
            kind: kind.to_string(),
            data,
        });
    }
}

pub struct ActiveDownload {
    pub file: File,
    pub received: u64,
    pub total_bytes: u64,
    pub last_progress_at: Instant,
    pub last_progress_bytes: u64,
}

pub fn spawn_upload_task(
    target: String,
    transfer_id: u32,
    local_path: String,
    remote_dir: String,
    out_tx: mpsc::Sender<(Channel, Vec<u8>)>,
    cancelled: Arc<Mutex<HashSet<u32>>>,
    events: Arc<Mutex<VecDeque<BridgeEvent>>>,
) {
    tokio::spawn(async move {
        let filename = Path::new(&local_path)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("upload.bin")
            .to_string();

        let total_bytes = std::fs::metadata(&local_path).map(|m| m.len()).unwrap_or(0);
        let start_msg = FileControlMsg::UploadStart {
            transfer_id,
            remote_dir,
            filename,
            total_bytes,
        };
        let Ok(start_bytes) = serde_json::to_vec(&start_msg) else {
            return;
        };
        if out_tx
            .send((Channel::FileTransfer, start_bytes))
            .await
            .is_err()
        {
            return;
        }

        let (chunk_tx, mut chunk_rx) = mpsc::channel::<Result<(Vec<u8>, u64), String>>(8);
        let cancel_reader = cancelled.clone();
        let path_owned = local_path.clone();

        tokio::task::spawn_blocking(move || {
            let mut file = match File::open(&path_owned) {
                Ok(f) => f,
                Err(e) => {
                    let _ = chunk_tx.blocking_send(Err(format!("open upload failed: {e}")));
                    return;
                }
            };
            let mut buf = vec![0u8; MAX_FILE_CHUNK_BYTES];
            let mut offset = 0u64;
            loop {
                if cancel_reader
                    .lock()
                    .map(|s| s.contains(&transfer_id))
                    .unwrap_or(false)
                {
                    break;
                }
                let n = match file.read(&mut buf) {
                    Ok(n) => n,
                    Err(e) => {
                        let _ = chunk_tx.blocking_send(Err(format!("read upload failed: {e}")));
                        return;
                    }
                };
                if n == 0 {
                    if offset == 0 {
                        let hdr = FileChunkHeader {
                            transfer_id,
                            offset: 0,
                            is_last: true,
                        };
                        if let Ok(encoded) = encode_file_chunk(&hdr, &[]) {
                            let _ = chunk_tx.blocking_send(Ok((encoded.to_vec(), 0)));
                        }
                    }
                    break;
                }
                let is_last = offset + (n as u64) >= total_bytes;
                let hdr = FileChunkHeader {
                    transfer_id,
                    offset,
                    is_last,
                };
                if let Ok(encoded) = encode_file_chunk(&hdr, &buf[..n]) {
                    offset += n as u64;
                    if chunk_tx
                        .blocking_send(Ok((encoded.to_vec(), offset)))
                        .is_err()
                    {
                        break;
                    }
                }
                if is_last {
                    break;
                }
            }
        });

        let mut last_progress_at = Instant::now() - PROGRESS_MIN_INTERVAL;
        let mut last_progress_bytes = 0u64;
        while let Some(item) = chunk_rx.recv().await {
            match item {
                Ok((bytes, sent)) => {
                    if out_tx.send((Channel::FileTransfer, bytes)).await.is_err() {
                        break;
                    }
                    let should_emit = sent >= total_bytes
                        || sent == 0
                        || last_progress_at.elapsed() >= PROGRESS_MIN_INTERVAL
                        || sent.saturating_sub(last_progress_bytes) >= PROGRESS_MIN_BYTES;
                    if should_emit {
                        last_progress_at = Instant::now();
                        last_progress_bytes = sent;
                        push_event(
                            &events,
                            &target,
                            "file_progress",
                            serde_json::json!({
                                "transfer_id": transfer_id,
                                "transferred": sent,
                                "total": total_bytes,
                                "direction": "upload",
                            }),
                        );
                    }
                }
                Err(msg) => {
                    push_event(
                        &events,
                        &target,
                        "file_error",
                        serde_json::json!({
                            "transfer_id": transfer_id,
                            "message": msg,
                        }),
                    );
                    break;
                }
            }
        }
    });
}

pub fn handle_inbound_file_frame(
    target: &str,
    plain: &[u8],
    active_downloads: &mut HashMap<u32, ActiveDownload>,
    events: &Arc<Mutex<VecDeque<BridgeEvent>>>,
) {
    if plain.first() == Some(&b'{') {
        let Ok(msg) = serde_json::from_slice::<FileControlMsg>(plain) else {
            return;
        };
        match msg {
            FileControlMsg::DirList {
                request_id,
                path,
                entries,
            } => {
                push_event(
                    events,
                    target,
                    "file_dir_list",
                    serde_json::json!({
                        "request_id": request_id,
                        "path": path,
                        "entries": entries,
                    }),
                );
            }
            FileControlMsg::ActionOk { request_id } => {
                push_event(
                    events,
                    target,
                    "file_action_ok",
                    serde_json::json!({ "request_id": request_id }),
                );
            }
            FileControlMsg::TransferDone {
                transfer_id,
                total_bytes,
            } => {
                if let Some(mut dl) = active_downloads.remove(&transfer_id) {
                    let _ = dl.file.flush();
                }
                push_event(
                    events,
                    target,
                    "file_done",
                    serde_json::json!({
                        "transfer_id": transfer_id,
                        "total_bytes": total_bytes,
                    }),
                );
            }
            FileControlMsg::Error {
                request_id,
                transfer_id,
                message,
            } => {
                if let Some(tid) = transfer_id {
                    active_downloads.remove(&tid);
                }
                push_event(
                    events,
                    target,
                    "file_error",
                    serde_json::json!({
                        "request_id": request_id,
                        "transfer_id": transfer_id,
                        "message": message,
                    }),
                );
            }
            _ => {}
        }
        return;
    }

    if let Ok((hdr, data)) = decode_file_chunk(plain)
        && let Some(dl) = active_downloads.get_mut(&hdr.transfer_id)
    {
        if hdr.offset != dl.received {
            let _ = dl.file.seek(SeekFrom::Start(hdr.offset));
        }
        if let Err(e) = dl.file.write_all(data) {
            let msg = format!("write download failed: {e}");
            active_downloads.remove(&hdr.transfer_id);
            push_event(
                events,
                target,
                "file_error",
                serde_json::json!({
                    "transfer_id": hdr.transfer_id,
                    "message": msg,
                }),
            );
            return;
        }
        dl.received = dl.received.max(hdr.offset + data.len() as u64);
        let received = dl.received;
        let total = dl.total_bytes;
        let should_emit = hdr.is_last
            || dl.last_progress_at.elapsed() >= PROGRESS_MIN_INTERVAL
            || received.saturating_sub(dl.last_progress_bytes) >= PROGRESS_MIN_BYTES;
        if should_emit {
            dl.last_progress_at = Instant::now();
            dl.last_progress_bytes = received;
            push_event(
                events,
                target,
                "file_progress",
                serde_json::json!({
                    "transfer_id": hdr.transfer_id,
                    "transferred": received,
                    "total": total,
                    "direction": "download",
                }),
            );
        }
        if hdr.is_last {
            let _ = dl.file.flush();
            active_downloads.remove(&hdr.transfer_id);
            push_event(
                events,
                target,
                "file_done",
                serde_json::json!({
                    "transfer_id": hdr.transfer_id,
                    "total_bytes": received,
                }),
            );
        }
    }
}

pub fn create_download_entry(local_path: &str) -> Result<ActiveDownload, String> {
    if let Some(parent) = Path::new(local_path).parent()
        && !parent.as_os_str().is_empty()
    {
        let _ = std::fs::create_dir_all(parent);
    }
    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(true)
        .open(local_path)
        .map_err(|e| format!("create local file: {e}"))?;
    Ok(ActiveDownload {
        file,
        received: 0,
        total_bytes: 0,
        last_progress_at: Instant::now() - PROGRESS_MIN_INTERVAL,
        last_progress_bytes: 0,
    })
}
