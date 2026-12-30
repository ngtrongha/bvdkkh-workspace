//! Clean-room wire protocol v1 for BVDKKH-Remote.
//!
//! Frame format (10-byte big-endian header + payload):
//! - `[0..2]`: magic `b"BK"`
//! - `[2]`   : protocol version (`1`)
//! - `[3]`   : channel id (`Channel`)
//! - `[4]`   : frame flags (`FrameFlags`)
//! - `[5]`   : reserved (`0`)
//! - `[6..10]`: payload length (`u32` big-endian, max `MAX_PAYLOAD_LEN`)

pub mod control;
pub mod file_transfer;
pub mod frame;
pub mod input;
pub mod media;
pub mod signaling;

pub use control::*;
pub use file_transfer::*;
pub use frame::*;
pub use input::*;
pub use media::*;
pub use signaling::*;
