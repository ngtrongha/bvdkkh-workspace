use bytes::Bytes;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;
use workspace_proto::{
    FileChunkHeader, FileControlMsg, FileEntry, FileEntryType, MAX_FILE_CHUNK_BYTES,
    encode_file_chunk,
};

#[derive(Default)]
pub struct FileSystemHandler {
    root_override: Option<PathBuf>,
}

impl FileSystemHandler {
    pub fn new() -> Self {
        Self::default()
    }

    /// Restricts all operations to a sandboxed root directory (useful for tests or scoped shares).
    pub fn with_root(root: PathBuf) -> Self {
        Self {
            root_override: Some(root),
        }
    }

    fn resolve_path(&self, raw: &str) -> Result<PathBuf, String> {
        let trimmed = raw.trim();
        if let Some(ref root) = self.root_override {
            let rel = trimmed.trim_start_matches(['/', '\\']);
            let candidate = if rel.is_empty() {
                root.clone()
            } else {
                root.join(rel)
            };
            let canon_root = root.canonicalize().unwrap_or_else(|_| root.clone());
            // Prevent '..' traversal outside sandbox
            let mut normalized = PathBuf::new();
            for comp in candidate.components() {
                match comp {
                    std::path::Component::ParentDir => {
                        if normalized != canon_root {
                            normalized.pop();
                        }
                    }
                    other => normalized.push(other),
                }
            }
            if !normalized.starts_with(&canon_root) && !normalized.starts_with(root) {
                return Err("path escapes sandbox root".to_string());
            }
            return Ok(normalized);
        }
        Ok(PathBuf::from(trimmed))
    }

    pub fn handle_control(&self, msg: &FileControlMsg) -> FileControlMsg {
        match msg {
            FileControlMsg::ReadDir {
                request_id,
                path,
                include_hidden,
            } => match self.read_dir(path, *include_hidden) {
                Ok(entries) => FileControlMsg::DirList {
                    request_id: *request_id,
                    path: path.clone(),
                    entries,
                },
                Err(e) => FileControlMsg::Error {
                    request_id: Some(*request_id),
                    transfer_id: None,
                    message: e,
                },
            },
            FileControlMsg::CreateDir { request_id, path } => match self.create_dir(path) {
                Ok(()) => FileControlMsg::ActionOk {
                    request_id: *request_id,
                },
                Err(e) => FileControlMsg::Error {
                    request_id: Some(*request_id),
                    transfer_id: None,
                    message: e,
                },
            },
            FileControlMsg::RemoveFile { request_id, path } => match self.remove_file(path) {
                Ok(()) => FileControlMsg::ActionOk {
                    request_id: *request_id,
                },
                Err(e) => FileControlMsg::Error {
                    request_id: Some(*request_id),
                    transfer_id: None,
                    message: e,
                },
            },
            FileControlMsg::RemoveDir {
                request_id,
                path,
                recursive,
            } => match self.remove_dir(path, *recursive) {
                Ok(()) => FileControlMsg::ActionOk {
                    request_id: *request_id,
                },
                Err(e) => FileControlMsg::Error {
                    request_id: Some(*request_id),
                    transfer_id: None,
                    message: e,
                },
            },
            FileControlMsg::Rename {
                request_id,
                path,
                new_name,
            } => match self.rename(path, new_name) {
                Ok(()) => FileControlMsg::ActionOk {
                    request_id: *request_id,
                },
                Err(e) => FileControlMsg::Error {
                    request_id: Some(*request_id),
                    transfer_id: None,
                    message: e,
                },
            },
            _ => FileControlMsg::Error {
                request_id: None,
                transfer_id: None,
                message: "unsupported file control message".to_string(),
            },
        }
    }

    pub fn read_dir(&self, path: &str, include_hidden: bool) -> Result<Vec<FileEntry>, String> {
        if self.root_override.is_none() && path.trim().is_empty() {
            #[cfg(windows)]
            {
                let mut drives = Vec::new();
                for letter in b'A'..=b'Z' {
                    let drive = format!("{}:\\", letter as char);
                    if Path::new(&drive).exists() {
                        drives.push(FileEntry {
                            name: drive,
                            entry_type: FileEntryType::DirDrive,
                            size: 0,
                            modified_time: 0,
                        });
                    }
                }
                return Ok(drives);
            }
        }

        let target = self.resolve_path(path)?;
        let iter = fs::read_dir(&target).map_err(|e| format!("read_dir: {e}"))?;
        let mut entries = Vec::new();
        for item in iter.flatten() {
            let name = item.file_name().to_string_lossy().to_string();
            if !include_hidden && name.starts_with('.') {
                continue;
            }
            let Ok(meta) = item.metadata() else {
                continue;
            };
            #[cfg(windows)]
            if !include_hidden {
                use std::os::windows::fs::MetadataExt;
                const FILE_ATTRIBUTE_HIDDEN: u32 = 0x2;
                const FILE_ATTRIBUTE_SYSTEM: u32 = 0x4;
                if (meta.file_attributes() & (FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM)) != 0 {
                    continue;
                }
            }
            let entry_type = if meta.file_type().is_symlink() {
                FileEntryType::DirLink
            } else if meta.is_dir() {
                FileEntryType::Dir
            } else {
                FileEntryType::File
            };
            let modified_time = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0);
            entries.push(FileEntry {
                name,
                entry_type,
                size: meta.len(),
                modified_time,
            });
        }
        Ok(entries)
    }

    pub fn create_dir(&self, path: &str) -> Result<(), String> {
        let target = self.resolve_path(path)?;
        fs::create_dir_all(target).map_err(|e| format!("create_dir: {e}"))
    }

    pub fn remove_file(&self, path: &str) -> Result<(), String> {
        let target = self.resolve_path(path)?;
        fs::remove_file(target).map_err(|e| format!("remove_file: {e}"))
    }

    pub fn remove_dir(&self, path: &str, recursive: bool) -> Result<(), String> {
        let target = self.resolve_path(path)?;
        if recursive {
            fs::remove_dir_all(target).map_err(|e| format!("remove_dir_all: {e}"))
        } else {
            fs::remove_dir(target).map_err(|e| format!("remove_dir: {e}"))
        }
    }

    pub fn rename(&self, path: &str, new_name: &str) -> Result<(), String> {
        let src = self.resolve_path(path)?;
        let parent = src.parent().ok_or_else(|| "no parent dir".to_string())?;
        let clean_name = Path::new(new_name)
            .file_name()
            .ok_or_else(|| "invalid new_name".to_string())?;
        let dst = parent.join(clean_name);
        fs::rename(src, dst).map_err(|e| format!("rename: {e}"))
    }

    pub fn read_file_chunks(&self, transfer_id: u32, path: &str) -> Result<Vec<Bytes>, String> {
        let target = self.resolve_path(path)?;
        let mut file = fs::File::open(&target).map_err(|e| format!("open: {e}"))?;
        let total = file.metadata().map(|m| m.len()).unwrap_or(0);
        let mut chunks = Vec::new();
        let mut buf = vec![0u8; MAX_FILE_CHUNK_BYTES];
        let mut offset: u64 = 0;

        loop {
            let n = file.read(&mut buf).map_err(|e| format!("read: {e}"))?;
            if n == 0 {
                if chunks.is_empty() {
                    let hdr = FileChunkHeader {
                        transfer_id,
                        offset: 0,
                        is_last: true,
                    };
                    chunks.push(encode_file_chunk(&hdr, &[]).map_err(|e| e.to_string())?);
                }
                break;
            }
            let is_last = offset + (n as u64) >= total;
            let hdr = FileChunkHeader {
                transfer_id,
                offset,
                is_last,
            };
            chunks.push(encode_file_chunk(&hdr, &buf[..n]).map_err(|e| e.to_string())?);
            offset += n as u64;
            if is_last {
                break;
            }
        }
        Ok(chunks)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn read_dir_filters_dotfiles_unless_include_hidden() {
        let nanos = std::time::SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("bvdkkh_ft_hidden_{nanos}"));
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("visible.txt"), b"ok").unwrap();
        fs::write(dir.join(".hidden_cfg"), b"secret").unwrap();

        let handler = FileSystemHandler::with_root(dir.clone());
        let without_hidden = handler.read_dir("", false).unwrap();
        assert_eq!(without_hidden.len(), 1);
        assert_eq!(without_hidden[0].name, "visible.txt");

        let with_hidden = handler.read_dir("", true).unwrap();
        assert_eq!(with_hidden.len(), 2);

        let _ = fs::remove_dir_all(dir);
    }
}
