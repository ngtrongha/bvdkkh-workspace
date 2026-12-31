//! In-memory storage backing all rewritten IT Ops modules (mirroring migrations 0008–0012).
//! Used in unit/integration tests without requiring a live PostgreSQL instance.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeviceGroupRecord {
    pub id: i64,
    pub guid: String,
    pub name: String,
    pub owner_user_id: Option<Uuid>,
    pub department_id: Option<Uuid>,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileTransferLogRecord {
    pub id: i64,
    pub remote_session_id: Option<Uuid>,
    pub actor_user_id: Option<Uuid>,
    pub device_code: String,
    pub direction: String,
    pub is_file: bool,
    pub path: String,
    pub size_bytes: i64,
    pub info: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeploymentPackageRecord {
    pub id: i64,
    pub name: String,
    pub version: String,
    pub file_name: String,
    pub file_path: String,
    pub file_size: i64,
    pub sha256: String,
    pub os: String,
    pub architecture: String,
    pub install_command: String,
    pub uninstall_command: String,
    pub description: String,
    pub is_active: bool,
    pub pre_check_reg_key: String,
    pub pre_check_reg_value: String,
    pub pre_check_reg_type: String,
    pub pre_check_reg_compare: String,
    pub pre_check_reg_expected: String,
    pub sample_path: String,
    pub created_by: Option<Uuid>,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeploymentJobRecord {
    pub id: i64,
    pub name: String,
    pub package_id: i64,
    pub target_type: String,
    pub status: String,
    pub scheduled_at: Option<DateTime<Utc>>,
    pub timeout_seconds: i32,
    pub retry_count: i32,
    pub reboot_policy: String,
    pub created_by: Option<Uuid>,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeploymentTargetRecord {
    pub id: i64,
    pub job_id: i64,
    pub device_code: String,
    pub group_guid: String,
    pub status: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeploymentResultRecord {
    pub id: i64,
    pub job_id: i64,
    pub device_code: String,
    pub status: String,
    pub exit_code: i32,
    pub message: String,
    pub need_reboot: bool,
    pub started_at: Option<DateTime<Utc>>,
    pub finished_at: Option<DateTime<Utc>>,
    pub retry_count: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeploymentLogRecord {
    pub id: i64,
    pub job_id: i64,
    pub device_code: String,
    pub log_type: String,
    pub content: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AgentHeartbeatRecord {
    pub device_code: String,
    pub agent_version: String,
    pub last_seen_at: DateTime<Utc>,
    pub os: String,
    pub hostname: String,
    pub ip_address: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WolLogRecord {
    pub id: i64,
    pub sender_id: String,
    pub sender_ip: String,
    pub operator_user_id: Option<Uuid>,
    pub operator_name: String,
    pub device_code: String,
    pub hostname: String,
    pub macs: String,
    pub subnet: String,
    pub job_status: String,
    pub relay_device_code: String,
    pub relay_hostname: String,
    pub relay_ip: String,
    pub relay_status: String,
    pub method: String,
    pub sent_count: i32,
    pub status: String,
    pub boot_status: String,
    pub boot_duration_sec: i32,
    pub woken_at: Option<DateTime<Utc>>,
    pub detail: String,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WallpaperConfigRecord {
    pub image_url: String,
    pub file_path: String,
    pub file_hash: String,
    pub image_width: i32,
    pub image_height: i32,
    pub pos_x: f64,
    pub pos_y: f64,
    pub max_width: f64,
    pub font_size: f64,
    pub text_color: String,
    pub updated_by: Option<Uuid>,
    pub updated_at: DateTime<Utc>,
}

impl Default for WallpaperConfigRecord {
    fn default() -> Self {
        Self {
            image_url: "/api/wallpaper/image".to_string(),
            file_path: String::new(),
            file_hash: String::new(),
            image_width: 1672,
            image_height: 941,
            pos_x: 760.0,
            pos_y: 101.0,
            max_width: 265.0,
            font_size: 32.0,
            text_color: "#296AC4".to_string(),
            updated_by: None,
            updated_at: Utc::now(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PrivacyScreenConfigRecord {
    pub enabled: bool,
    pub default_reason: String,
    pub organization_title: String,
    pub message_template: String,
    pub subtitle: String,
    pub default_department: String,
    pub auto_enable_mode: String,
    pub updated_by: Option<Uuid>,
    pub updated_at: DateTime<Utc>,
}

impl Default for PrivacyScreenConfigRecord {
    fn default() -> Self {
        Self {
            enabled: false,
            default_reason: String::new(),
            organization_title: "BỆNH VIỆN ĐA KHOA KHÁNH HÒA".to_string(),
            message_template: "Phòng Công nghệ thông tin đang hỗ trợ thiết bị này".to_string(),
            subtitle: "Vui lòng giữ kết nối để kỹ thuật viên hoàn tất xử lý".to_string(),
            default_department: "Phòng Công nghệ thông tin".to_string(),
            auto_enable_mode: "manual".to_string(),
            updated_by: None,
            updated_at: Utc::now(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SupportTicketRecord {
    pub id: i64,
    pub device_code: String,
    pub requester_user_id: Option<Uuid>,
    pub department_id: Option<Uuid>,
    pub hostname: String,
    pub username: String,
    pub ip_address: String,
    pub os: String,
    pub category: String,
    pub priority: String,
    pub description: String,
    pub contact_name: String,
    pub contact_phone: String,
    pub logs: String,
    pub status: String,
    pub assigned_user_id: Option<Uuid>,
    pub assigned_admin: String,
    pub assigned_at: Option<DateTime<Utc>>,
    pub session_id: String,
    pub started_at: Option<DateTime<Utc>>,
    pub ended_at: Option<DateTime<Utc>>,
    pub duration_seconds: i32,
    pub resolution_note: String,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SupportTvTokenRecord {
    pub id: i64,
    pub name: String,
    pub token_hash: String,
    pub created_by: Option<Uuid>,
    pub created_at: DateTime<Utc>,
    pub last_used_at: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ItDutySettingsRecord {
    pub shift_start: String,
    pub completed_limit: i32,
    pub updated_at: DateTime<Utc>,
}

impl Default for ItDutySettingsRecord {
    fn default() -> Self {
        Self {
            shift_start: "07:00".to_string(),
            completed_limit: 5,
            updated_at: Utc::now(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ItDutyShiftRecord {
    pub id: i64,
    pub user_id: Uuid,
    pub starts_at: DateTime<Utc>,
    pub ends_at: DateTime<Utc>,
    pub compensatory_date: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManualTaskRecord {
    pub id: i64,
    pub title: String,
    pub description: String,
    pub status: String,
    pub priority: String,
    pub assignee_user_id: Option<Uuid>,
    pub created_by: Option<Uuid>,
    pub due_at: Option<DateTime<Utc>>,
    pub daily_sequence: i32,
    pub started_at: Option<DateTime<Utc>>,
    pub ended_at: Option<DateTime<Utc>>,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManualTaskAttachmentRecord {
    pub id: i64,
    pub task_id: i64,
    pub kind: String,
    pub value: String,
    pub file_name: String,
    pub disk_name: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManualTaskAssigneeRecord {
    pub id: i64,
    pub task_id: i64,
    pub user_id: Uuid,
    pub completed_at: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TaskAssignmentEventRecord {
    pub id: i64,
    pub task_id: i64,
    pub user_id: Uuid,
    pub title: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TaskDocumentAnalysisRecord {
    pub id: Uuid,
    pub requester_user_id: Option<Uuid>,
    pub file_name: String,
    pub status: String,
    pub stage: String,
    pub result_json: serde_json::Value,
    pub error_message: String,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SystemSettingRecord {
    pub key: String,
    pub name: String,
    pub value: String,
    pub updated_by: Option<Uuid>,
    pub updated_at: DateTime<Utc>,
}

pub struct ItOpsMemoryDb {
    next_id: i64,
    pub device_groups: HashMap<String, DeviceGroupRecord>,
    pub device_group_members: HashSet<(String, String)>,
    pub file_transfer_logs: Vec<FileTransferLogRecord>,
    pub deployment_packages: HashMap<i64, DeploymentPackageRecord>,
    pub deployment_jobs: HashMap<i64, DeploymentJobRecord>,
    pub deployment_targets: Vec<DeploymentTargetRecord>,
    pub deployment_results: HashMap<(i64, String), DeploymentResultRecord>,
    pub deployment_logs: Vec<DeploymentLogRecord>,
    pub agent_heartbeats: HashMap<String, AgentHeartbeatRecord>,
    pub wol_logs: HashMap<i64, WolLogRecord>,
    pub wallpaper_config: WallpaperConfigRecord,
    pub wallpaper_bytes: Option<(String, Vec<u8>)>,
    pub privacy_screen_config: PrivacyScreenConfigRecord,
    pub support_tickets: HashMap<i64, SupportTicketRecord>,
    pub support_tv_tokens: HashMap<i64, SupportTvTokenRecord>,
    pub it_duty_settings: ItDutySettingsRecord,
    pub it_duty_shifts: HashMap<i64, ItDutyShiftRecord>,
    pub manual_tasks: HashMap<i64, ManualTaskRecord>,
    pub manual_task_attachments: HashMap<i64, ManualTaskAttachmentRecord>,
    pub manual_task_daily_sequences: HashMap<String, i32>,
    pub manual_task_assignees: HashMap<(i64, Uuid), ManualTaskAssigneeRecord>,
    pub task_assignment_events: Vec<TaskAssignmentEventRecord>,
    pub task_document_analyses: HashMap<Uuid, TaskDocumentAnalysisRecord>,
    pub system_settings: HashMap<String, SystemSettingRecord>,
}

impl Default for ItOpsMemoryDb {
    fn default() -> Self {
        Self {
            next_id: 1,
            device_groups: HashMap::new(),
            device_group_members: HashSet::new(),
            file_transfer_logs: Vec::new(),
            deployment_packages: HashMap::new(),
            deployment_jobs: HashMap::new(),
            deployment_targets: Vec::new(),
            deployment_results: HashMap::new(),
            deployment_logs: Vec::new(),
            agent_heartbeats: HashMap::new(),
            wol_logs: HashMap::new(),
            wallpaper_config: WallpaperConfigRecord::default(),
            wallpaper_bytes: None,
            privacy_screen_config: PrivacyScreenConfigRecord::default(),
            support_tickets: HashMap::new(),
            support_tv_tokens: HashMap::new(),
            it_duty_settings: ItDutySettingsRecord::default(),
            it_duty_shifts: HashMap::new(),
            manual_tasks: HashMap::new(),
            manual_task_attachments: HashMap::new(),
            manual_task_daily_sequences: HashMap::new(),
            manual_task_assignees: HashMap::new(),
            task_assignment_events: Vec::new(),
            task_document_analyses: HashMap::new(),
            system_settings: HashMap::new(),
        }
    }
}

impl ItOpsMemoryDb {
    pub fn alloc_id(&mut self) -> i64 {
        let id = self.next_id;
        self.next_id += 1;
        id
    }
}
