use crate::frame::ProtoError;
use bytes::{BufMut, Bytes, BytesMut};
use serde::{Deserialize, Serialize};

pub const FILE_CHUNK_HEADER_LEN: usize = 13;
pub const MAX_FILE_CHUNK_BYTES: usize = 65_536;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FileEntryType {
    Dir,
    DirDrive,
    DirLink,
    File,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileEntry {
    pub name: String,
    pub entry_type: FileEntryType,
    pub size: u64,
    pub modified_time: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum FileControlMsg {
    ReadDir {
        #[serde(default)]
        request_id: u32,
        path: String,
        #[serde(default)]
        include_hidden: bool,
    },
    DirList {
        request_id: u32,
        path: String,
        entries: Vec<FileEntry>,
    },
    CreateDir {
        #[serde(default)]
        request_id: u32,
        path: String,
    },
    RemoveFile {
        #[serde(default)]
        request_id: u32,
        path: String,
    },
    RemoveDir {
        #[serde(default)]
        request_id: u32,
        path: String,
        #[serde(default)]
        recursive: bool,
    },
    Rename {
        #[serde(default)]
        request_id: u32,
        path: String,
        new_name: String,
    },
    DownloadStart {
        transfer_id: u32,
        remote_path: String,
    },
    UploadStart {
        transfer_id: u32,
        remote_dir: String,
        filename: String,
        total_bytes: u64,
    },
    TransferDone {
        transfer_id: u32,
        total_bytes: u64,
    },
    TransferCancel {
        transfer_id: u32,
    },
    ActionOk {
        request_id: u32,
    },
    Error {
        request_id: Option<u32>,
        transfer_id: Option<u32>,
        message: String,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FileChunkHeader {
    pub transfer_id: u32,
    pub offset: u64,
    pub is_last: bool,
}

pub fn encode_file_chunk(header: &FileChunkHeader, data: &[u8]) -> Result<Bytes, ProtoError> {
    if data.len() > MAX_FILE_CHUNK_BYTES {
        return Err(ProtoError::PayloadTooLarge(data.len()));
    }
    let mut buf = BytesMut::with_capacity(FILE_CHUNK_HEADER_LEN + data.len());
    buf.put_u32(header.transfer_id);
    buf.put_u64(header.offset);
    buf.put_u8(u8::from(header.is_last));
    buf.put_slice(data);
    Ok(buf.freeze())
}

pub fn decode_file_chunk(payload: &[u8]) -> Result<(FileChunkHeader, &[u8]), ProtoError> {
    if payload.len() < FILE_CHUNK_HEADER_LEN {
        return Err(ProtoError::Truncated);
    }
    let header = FileChunkHeader {
        transfer_id: u32::from_be_bytes([payload[0], payload[1], payload[2], payload[3]]),
        offset: u64::from_be_bytes([
            payload[4],
            payload[5],
            payload[6],
            payload[7],
            payload[8],
            payload[9],
            payload[10],
            payload[11],
        ]),
        is_last: payload[12] != 0,
    };
    Ok((header, &payload[FILE_CHUNK_HEADER_LEN..]))
}
