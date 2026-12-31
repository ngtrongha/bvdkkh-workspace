use crate::org::PresenceStatus;
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

// Fixed UUIDs for the 10 seeded system hospital positions
pub const POS_SUPER_ADMIN: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000000);
pub const POS_ADMIN_IT: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000001);
pub const POS_BOARD_DIRECTOR: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000002);
pub const POS_DEPT_HEAD: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000003);
pub const POS_DEPUTY_HEAD: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000004);
pub const POS_HEAD_NURSE: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000005);
pub const POS_DOCTOR: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000006);
pub const POS_NURSE: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000007);
pub const POS_STAFF: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000008);
pub const POS_IT_TECH: Uuid = Uuid::from_u128(0x00000000_0000_4000_8000_000000000009);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Permission {
    #[serde(rename = "users:manage", alias = "manage_users")]
    UsersManage,
    #[serde(rename = "users:manage_admin")]
    UsersManageAdmin,
    #[serde(rename = "departments:manage", alias = "manage_departments")]
    DepartmentsManage,
    #[serde(rename = "positions:manage", alias = "manage_positions")]
    PositionsManage,
    #[serde(rename = "audit:view", alias = "view_audit_logs")]
    AuditView,
    #[serde(rename = "directory:view_all", alias = "view_all_users")]
    DirectoryViewAll,
    #[serde(rename = "chat:broadcast_all", alias = "broadcast_all_hospital")]
    ChatBroadcastAll,
    #[serde(rename = "chat:create_dept_room", alias = "create_department_room")]
    ChatCreateDeptRoom,
    #[serde(rename = "chat:create_group", alias = "create_group_chat")]
    ChatCreateGroup,
    #[serde(rename = "chat:send_urgent", alias = "send_urgent_alert")]
    ChatSendUrgent,
    #[serde(rename = "dashboard:view")]
    DashboardView,
    #[serde(rename = "devices:view")]
    DevicesView,
    #[serde(rename = "devices:control")]
    DevicesControl,
    #[serde(rename = "devices:vip_override")]
    DevicesVipOverride,
    #[serde(rename = "devices:vip_manage")]
    DevicesVipManage,
    #[serde(rename = "device_groups:manage")]
    DeviceGroupsManage,
    #[serde(rename = "jobs:manage")]
    JobsManage,
    #[serde(rename = "packages:manage")]
    PackagesManage,
    #[serde(rename = "support:manage")]
    SupportManage,
    #[serde(rename = "it_duty:manage")]
    ItDutyManage,
    #[serde(rename = "tasks:manage")]
    TasksManage,
    #[serde(rename = "tasks:work")]
    TasksWork,
    #[serde(rename = "sessions:view")]
    SessionsView,
    #[serde(rename = "wallpaper:manage")]
    WallpaperManage,
    #[serde(rename = "settings:manage")]
    SettingsManage,
}

impl Permission {
    pub fn all() -> Vec<Self> {
        vec![
            Self::UsersManage,
            Self::UsersManageAdmin,
            Self::DepartmentsManage,
            Self::PositionsManage,
            Self::AuditView,
            Self::DirectoryViewAll,
            Self::ChatBroadcastAll,
            Self::ChatCreateDeptRoom,
            Self::ChatCreateGroup,
            Self::ChatSendUrgent,
            Self::DashboardView,
            Self::DevicesView,
            Self::DevicesControl,
            Self::DevicesVipOverride,
            Self::DevicesVipManage,
            Self::DeviceGroupsManage,
            Self::JobsManage,
            Self::PackagesManage,
            Self::SupportManage,
            Self::ItDutyManage,
            Self::TasksManage,
            Self::TasksWork,
            Self::SessionsView,
            Self::WallpaperManage,
            Self::SettingsManage,
        ]
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::UsersManage => "users:manage",
            Self::UsersManageAdmin => "users:manage_admin",
            Self::DepartmentsManage => "departments:manage",
            Self::PositionsManage => "positions:manage",
            Self::AuditView => "audit:view",
            Self::DirectoryViewAll => "directory:view_all",
            Self::ChatBroadcastAll => "chat:broadcast_all",
            Self::ChatCreateDeptRoom => "chat:create_dept_room",
            Self::ChatCreateGroup => "chat:create_group",
            Self::ChatSendUrgent => "chat:send_urgent",
            Self::DashboardView => "dashboard:view",
            Self::DevicesView => "devices:view",
            Self::DevicesControl => "devices:control",
            Self::DevicesVipOverride => "devices:vip_override",
            Self::DevicesVipManage => "devices:vip_manage",
            Self::DeviceGroupsManage => "device_groups:manage",
            Self::JobsManage => "jobs:manage",
            Self::PackagesManage => "packages:manage",
            Self::SupportManage => "support:manage",
            Self::ItDutyManage => "it_duty:manage",
            Self::TasksManage => "tasks:manage",
            Self::TasksWork => "tasks:work",
            Self::SessionsView => "sessions:view",
            Self::WallpaperManage => "wallpaper:manage",
            Self::SettingsManage => "settings:manage",
        }
    }

    pub fn from_str_opt(raw: &str) -> Option<Self> {
        match raw.trim() {
            "users:manage" | "manage_users" => Some(Self::UsersManage),
            "users:manage_admin" => Some(Self::UsersManageAdmin),
            "departments:manage" | "manage_departments" => Some(Self::DepartmentsManage),
            "positions:manage" | "manage_positions" => Some(Self::PositionsManage),
            "audit:view" | "view_audit_logs" => Some(Self::AuditView),
            "directory:view_all" | "view_all_users" => Some(Self::DirectoryViewAll),
            "chat:broadcast_all" | "broadcast_all_hospital" => Some(Self::ChatBroadcastAll),
            "chat:create_dept_room" | "create_department_room" => Some(Self::ChatCreateDeptRoom),
            "chat:create_group" | "create_group_chat" => Some(Self::ChatCreateGroup),
            "chat:send_urgent" | "send_urgent_alert" => Some(Self::ChatSendUrgent),
            "dashboard:view" => Some(Self::DashboardView),
            "devices:view" => Some(Self::DevicesView),
            "devices:control" => Some(Self::DevicesControl),
            "devices:vip_override" => Some(Self::DevicesVipOverride),
            "devices:vip_manage" => Some(Self::DevicesVipManage),
            "device_groups:manage" => Some(Self::DeviceGroupsManage),
            "jobs:manage" => Some(Self::JobsManage),
            "packages:manage" => Some(Self::PackagesManage),
            "support:manage" => Some(Self::SupportManage),
            "it_duty:manage" => Some(Self::ItDutyManage),
            "tasks:manage" => Some(Self::TasksManage),
            "tasks:work" => Some(Self::TasksWork),
            "sessions:view" => Some(Self::SessionsView),
            "wallpaper:manage" => Some(Self::WallpaperManage),
            "settings:manage" => Some(Self::SettingsManage),
            _ => None,
        }
    }
}

/// Fail-closed check determining whether a user with `permissions` may initiate a
/// remote control session against a target device.
pub fn can_control_device(
    permissions: &[Permission],
    is_vip: bool,
    is_in_vip_allowlist: bool,
) -> bool {
    if !permissions.contains(&Permission::DevicesControl) {
        return false;
    }
    if !is_vip {
        return true;
    }
    permissions.contains(&Permission::DevicesVipOverride) || is_in_vip_allowlist
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VisibilityScope {
    AllHospital,
    DepartmentTree,
    #[default]
    SameDepartment,
    SelectedDepartments,
}

impl VisibilityScope {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::AllHospital => "all_hospital",
            Self::DepartmentTree => "department_tree",
            Self::SameDepartment => "same_department",
            Self::SelectedDepartments => "selected_departments",
        }
    }

    pub fn from_db_str(raw: &str) -> Self {
        match raw.trim() {
            "all_hospital" => Self::AllHospital,
            "department_tree" | "department_subtree" => Self::DepartmentTree,
            "selected_departments" => Self::SelectedDepartments,
            _ => Self::SameDepartment,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PositionDto {
    pub id: Uuid,
    pub code: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
    pub level: i32,
    #[serde(default)]
    pub is_system: bool,
    #[serde(default)]
    pub permissions: Vec<Permission>,
    #[serde(default)]
    pub default_visibility_scope: VisibilityScope,
    #[serde(default)]
    pub default_visible_department_ids: Vec<Uuid>,
    #[serde(default)]
    pub user_count: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreatePositionRequest {
    pub code: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
    pub level: Option<i32>,
    #[serde(default)]
    pub permissions: Vec<Permission>,
    #[serde(default)]
    pub default_visibility_scope: VisibilityScope,
    #[serde(default)]
    pub default_visible_department_ids: Vec<Uuid>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdatePositionRequest {
    pub code: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
    pub level: Option<i32>,
    #[serde(default)]
    pub permissions: Vec<Permission>,
    #[serde(default)]
    pub default_visibility_scope: VisibilityScope,
    #[serde(default)]
    pub default_visible_department_ids: Vec<Uuid>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UserRole {
    Admin,
    DepartmentHead,
    Doctor,
    Nurse,
    Staff,
}

impl UserRole {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Admin => "admin",
            Self::DepartmentHead => "department_head",
            Self::Doctor => "doctor",
            Self::Nurse => "nurse",
            Self::Staff => "staff",
        }
    }

    pub fn is_admin(&self) -> bool {
        matches!(self, Self::Admin)
    }

    pub fn default_position_id(&self) -> Uuid {
        match self {
            Self::Admin => POS_ADMIN_IT,
            Self::DepartmentHead => POS_DEPT_HEAD,
            Self::Doctor => POS_DOCTOR,
            Self::Nurse => POS_NURSE,
            Self::Staff => POS_STAFF,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AccountStatus {
    PendingActivation,
    Active,
    Suspended,
    Deactivated,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeviceRegistration {
    pub device_id: Uuid,
    pub machine_name: String,
    pub os_platform: String,
    pub app_version: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LoginRequest {
    pub employee_code: String,
    #[serde(default)]
    pub password: String,
    pub totp_code: Option<String>,
    #[serde(default, alias = "tfaTicket")]
    pub tfa_ticket: Option<String>,
    pub device: DeviceRegistration,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConfirmTfaEnrollRequest {
    pub tfa_setup_ticket: String,
    pub totp_code: String,
    pub device: DeviceRegistration,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ActivateAccountRequest {
    pub employee_code: String,
    pub activation_code: String,
    pub new_password: String,
    pub device: DeviceRegistration,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RefreshTokenRequest {
    pub refresh_token: String,
    pub device_id: Uuid,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AuthResponse {
    pub access_token: String,
    pub refresh_token: String,
    pub expires_in_seconds: i64,
    pub user_id: Uuid,
    pub employee_code: String,
    pub full_name: String,
    pub role: UserRole,
    pub must_change_password: bool,
    pub issued_at: DateTime<Utc>,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub department_id: Uuid,
    #[serde(default)]
    pub position_id: Option<Uuid>,
    #[serde(default)]
    pub position_code: String,
    #[serde(default)]
    pub position_name: String,
    #[serde(default)]
    pub position_level: i32,
    #[serde(default)]
    pub is_super_admin: bool,
    #[serde(default)]
    pub totp_enabled: bool,
    #[serde(default)]
    pub permissions: Vec<Permission>,
    #[serde(default)]
    pub effective_visibility_scope: VisibilityScope,
    #[serde(default)]
    pub visible_department_ids: Vec<Uuid>,
    #[serde(default)]
    pub avatar_version: i64,
    #[serde(default)]
    pub presence: PresenceStatus,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MeProfileDto {
    pub id: Uuid,
    pub employee_code: String,
    pub full_name: String,
    pub title: String,
    pub department_id: Uuid,
    pub role: UserRole,
    pub position_id: Option<Uuid>,
    #[serde(default)]
    pub position_code: String,
    pub position_name: String,
    #[serde(default)]
    pub position_level: i32,
    #[serde(default)]
    pub is_super_admin: bool,
    #[serde(default)]
    pub totp_enabled: bool,
    pub permissions: Vec<Permission>,
    pub effective_visibility_scope: VisibilityScope,
    pub visible_department_ids: Vec<Uuid>,
    pub avatar_version: i64,
    pub presence: PresenceStatus,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProvisionUserRequest {
    pub employee_code: String,
    pub full_name: String,
    pub title: String,
    pub department_id: Uuid,
    pub role: UserRole,
    pub activation_ttl_hours: Option<u32>,
    #[serde(default)]
    pub position_id: Option<Uuid>,
    #[serde(default)]
    pub visibility_scope_override: Option<VisibilityScope>,
    #[serde(default)]
    pub visible_department_ids_override: Option<Vec<Uuid>>,
    #[serde(default)]
    pub storage_quota_bytes: Option<u64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateAdminUserRequest {
    pub full_name: String,
    pub title: String,
    pub department_id: Uuid,
    pub role: UserRole,
    #[serde(default)]
    pub position_id: Option<Uuid>,
    #[serde(default)]
    pub visibility_scope_override: Option<VisibilityScope>,
    #[serde(default)]
    pub visible_department_ids_override: Option<Vec<Uuid>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProvisionUserResponse {
    pub user_id: Uuid,
    pub employee_code: String,
    pub activation_code: String,
    pub expires_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BulkProvisionRequest {
    pub users: Vec<ProvisionUserRequest>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BulkProvisionError {
    pub employee_code: String,
    pub reason: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BulkProvisionResponse {
    pub provisioned: Vec<ProvisionUserResponse>,
    pub errors: Vec<BulkProvisionError>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AdminUserSummary {
    pub id: Uuid,
    pub employee_code: String,
    pub full_name: String,
    pub title: String,
    pub department_id: Uuid,
    pub department_name: String,
    pub role: UserRole,
    pub status: AccountStatus,
    pub active_devices: u32,
    pub updated_at: DateTime<Utc>,
    #[serde(default)]
    pub position_id: Option<Uuid>,
    #[serde(default)]
    pub position_name: String,
    #[serde(default)]
    pub visibility_scope_override: Option<VisibilityScope>,
    #[serde(default)]
    pub visible_department_ids_override: Option<Vec<Uuid>>,
    #[serde(default)]
    pub effective_visibility_scope: VisibilityScope,
    #[serde(default)]
    pub avatar_version: i64,
    #[serde(default)]
    pub presence: PresenceStatus,
    #[serde(default = "crate::documents::default_storage_quota_bytes")]
    pub storage_quota_bytes: u64,
    #[serde(default)]
    pub storage_used_bytes: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateUserStatusRequest {
    pub status: AccountStatus,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AuditSeverity {
    #[default]
    Info,
    Warning,
    Critical,
}

impl AuditSeverity {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Info => "info",
            Self::Warning => "warning",
            Self::Critical => "critical",
        }
    }

    pub fn from_db_str(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "warning" => Self::Warning,
            "critical" => Self::Critical,
            _ => Self::Info,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AuditOutcome {
    #[default]
    Success,
    Failure,
    Denied,
}

impl AuditOutcome {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Success => "success",
            Self::Failure => "failure",
            Self::Denied => "denied",
        }
    }

    pub fn from_db_str(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "failure" => Self::Failure,
            "denied" => Self::Denied,
            _ => Self::Success,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AuditCategory {
    Auth,
    Admin,
    User,
    Chat,
    Media,
    Call,
    Remote,
    Deployment,
    Security,
    #[default]
    System,
}

impl AuditCategory {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Auth => "auth",
            Self::Admin => "admin",
            Self::User => "user",
            Self::Chat => "chat",
            Self::Media => "media",
            Self::Call => "call",
            Self::Remote => "remote",
            Self::Deployment => "deployment",
            Self::Security => "security",
            Self::System => "system",
        }
    }

    pub fn from_db_str(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "auth" => Self::Auth,
            "admin" => Self::Admin,
            "user" => Self::User,
            "chat" => Self::Chat,
            "media" => Self::Media,
            "call" => Self::Call,
            "remote" => Self::Remote,
            "deployment" => Self::Deployment,
            "security" => Self::Security,
            _ => Self::System,
        }
    }

    pub fn infer_from_action(action: &str) -> Self {
        match action.split('.').next().unwrap_or_default() {
            "auth" => Self::Auth,
            "admin" => Self::Admin,
            "user" => Self::User,
            "chat" => Self::Chat,
            "media" => Self::Media,
            "call" => Self::Call,
            "remote" => Self::Remote,
            "deployment" | "wol" => Self::Deployment,
            "security" => Self::Security,
            _ => Self::System,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AuditLogDto {
    pub id: Uuid,
    #[serde(default)]
    pub seq_no: i64,
    pub actor_user_id: Option<Uuid>,
    #[serde(default)]
    pub actor_employee_code: Option<String>,
    #[serde(default)]
    pub actor_full_name: Option<String>,
    pub actor_device_id: Option<Uuid>,
    #[serde(default)]
    pub actor_ip: Option<String>,
    #[serde(default)]
    pub user_agent: Option<String>,
    #[serde(default)]
    pub request_id: Option<String>,
    #[serde(default)]
    pub category: AuditCategory,
    #[serde(default)]
    pub severity: AuditSeverity,
    #[serde(default)]
    pub outcome: AuditOutcome,
    pub action: String,
    pub target_type: String,
    pub target_id: Option<Uuid>,
    pub metadata_json: String,
    #[serde(default)]
    pub prev_hash: String,
    #[serde(default)]
    pub entry_hash: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct AuditLogSummaryDto {
    pub total_24h: i64,
    pub critical_24h: i64,
    pub warning_24h: i64,
    pub failure_24h: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AuditLogPageResponse {
    pub items: Vec<AuditLogDto>,
    pub total: i64,
    pub limit: usize,
    pub offset: usize,
    pub has_more: bool,
    pub summary: AuditLogSummaryDto,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AuditChainVerifyResponse {
    pub valid: bool,
    pub checked_count: i64,
    pub legacy_count: i64,
    pub first_broken_seq: Option<i64>,
    pub first_broken_id: Option<Uuid>,
    pub latest_seq: i64,
    pub latest_hash: Option<String>,
    pub message: String,
}

impl AccountStatus {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::PendingActivation => "pending_activation",
            Self::Active => "active",
            Self::Suspended => "suspended",
            Self::Deactivated => "deactivated",
        }
    }

    pub fn from_db_str(raw: &str) -> Self {
        match raw {
            "active" => Self::Active,
            "suspended" => Self::Suspended,
            "deactivated" => Self::Deactivated,
            _ => Self::PendingActivation,
        }
    }
}

impl UserRole {
    pub fn from_db_str(raw: &str) -> Self {
        match raw {
            "admin" => Self::Admin,
            "department_head" => Self::DepartmentHead,
            "doctor" => Self::Doctor,
            "nurse" => Self::Nurse,
            _ => Self::Staff,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn permission_and_visibility_round_trip() {
        let all = Permission::all();
        assert_eq!(all.len(), 25);
        for perm in all {
            assert_eq!(Permission::from_str_opt(perm.as_str()), Some(perm));
            let json = serde_json::to_string(&perm).unwrap();
            assert_eq!(json, format!("\"{}\"", perm.as_str()));
            let parsed: Permission = serde_json::from_str(&json).unwrap();
            assert_eq!(parsed, perm);
        }
        // Legacy snake_case aliases still deserialize cleanly into canonical variants.
        assert_eq!(
            Permission::from_str_opt("manage_users"),
            Some(Permission::UsersManage)
        );
        assert_eq!(
            Permission::from_str_opt("view_audit_logs"),
            Some(Permission::AuditView)
        );
        let legacy_parsed: Permission = serde_json::from_str("\"manage_departments\"").unwrap();
        assert_eq!(legacy_parsed, Permission::DepartmentsManage);
        assert_eq!(
            serde_json::to_string(&legacy_parsed).unwrap(),
            "\"departments:manage\""
        );
        assert_eq!(
            VisibilityScope::from_db_str(VisibilityScope::SelectedDepartments.as_str()),
            VisibilityScope::SelectedDepartments
        );
        assert_eq!(
            VisibilityScope::from_db_str("department_subtree"),
            VisibilityScope::DepartmentTree
        );
        assert_eq!(UserRole::Doctor.default_position_id(), POS_DOCTOR);
        assert_ne!(POS_SUPER_ADMIN, POS_ADMIN_IT);
        assert_ne!(POS_IT_TECH, POS_ADMIN_IT);
    }

    #[test]
    fn can_control_device_enforces_rbac_and_vip_lock() {
        // Staff without devices:control is denied on both normal and VIP devices.
        assert!(!can_control_device(
            &[Permission::ChatCreateGroup],
            false,
            false
        ));
        assert!(!can_control_device(
            &[Permission::ChatCreateGroup],
            true,
            true
        ));

        // IT tech with devices:control (no vip_override) allowed on normal devices.
        let it_tech = [Permission::DevicesView, Permission::DevicesControl];
        assert!(can_control_device(&it_tech, false, false));
        // Denied on VIP device unless explicitly in allowlist.
        assert!(!can_control_device(&it_tech, true, false));
        assert!(can_control_device(&it_tech, true, true));

        // Admin with devices:control + devices:vip_override allowed on VIP devices.
        let admin = [Permission::DevicesControl, Permission::DevicesVipOverride];
        assert!(can_control_device(&admin, true, false));

        // devices:vip_override alone WITHOUT devices:control must fail closed.
        assert!(!can_control_device(
            &[Permission::DevicesVipOverride],
            true,
            true
        ));
        assert!(!can_control_device(
            &[Permission::DevicesVipOverride],
            false,
            false
        ));
    }

    #[test]
    fn audit_enums_round_trip_and_infer_category() {
        for sev in [
            AuditSeverity::Info,
            AuditSeverity::Warning,
            AuditSeverity::Critical,
        ] {
            assert_eq!(AuditSeverity::from_db_str(sev.as_str()), sev);
        }
        for out in [
            AuditOutcome::Success,
            AuditOutcome::Failure,
            AuditOutcome::Denied,
        ] {
            assert_eq!(AuditOutcome::from_db_str(out.as_str()), out);
        }
        for cat in [
            AuditCategory::Auth,
            AuditCategory::Admin,
            AuditCategory::User,
            AuditCategory::Chat,
            AuditCategory::Media,
            AuditCategory::Call,
            AuditCategory::Remote,
            AuditCategory::Deployment,
            AuditCategory::Security,
            AuditCategory::System,
        ] {
            assert_eq!(AuditCategory::from_db_str(cat.as_str()), cat);
        }
        assert_eq!(
            AuditCategory::infer_from_action("auth.login_failed"),
            AuditCategory::Auth
        );
        assert_eq!(
            AuditCategory::infer_from_action("media.malware_blocked"),
            AuditCategory::Media
        );
        assert_eq!(
            AuditCategory::infer_from_action("remote.session_issued"),
            AuditCategory::Remote
        );
        assert_eq!(
            AuditCategory::infer_from_action("deployment.job_created"),
            AuditCategory::Deployment
        );
        assert_eq!(
            AuditCategory::infer_from_action("wol.packet_sent"),
            AuditCategory::Deployment
        );
        assert_eq!(
            AuditCategory::infer_from_action("security.permission_denied"),
            AuditCategory::Security
        );
        assert_eq!(
            AuditCategory::infer_from_action("unknown_action"),
            AuditCategory::System
        );
    }
}
