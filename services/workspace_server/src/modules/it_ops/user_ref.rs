//! Shared user directory & integer/UUID reference bridge for WebAdmin IT Ops endpoints.
//! Allows WebAdmin (`int` legacy_remote_user_id) and native clients (`Uuid`) to interoperate
//! cleanly without leaking credentials or secrets.

use crate::error::AppError;
use crate::modules::access::parse_permissions_json;
use crate::store::DataStore;
use chrono::{DateTime, Utc};
use serde::Deserialize;
use shared_protocol::auth::{AccountStatus, Permission, UserRole};
use sqlx::Row;
use std::collections::HashMap;
use uuid::Uuid;

/// Accepts either a UUID string (`"019..."`) or a WebAdmin integer user ID (`1`, `2`, ...).
#[derive(Debug, Clone, Deserialize)]
#[serde(untagged)]
pub enum UserRef {
    Uuid(Uuid),
    Int(i64),
}

impl UserRef {
    /// Returns true if this reference represents an explicit "unassigned" sentinel (`0` or negative).
    pub fn is_zero(&self) -> bool {
        matches!(self, UserRef::Int(id) if *id <= 0)
    }
}

#[derive(Debug, Clone)]
pub struct UserDirEntry {
    pub uuid: Uuid,
    pub web_id: i64,
    pub employee_code: String,
    pub full_name: String,
    pub email: String,
    pub department_name: String,
    pub active: bool,
    pub it_duty_eligible: bool,
    pub is_admin: bool,
    pub is_super_admin: bool,
    pub permissions: Vec<String>,
    pub created_at: DateTime<Utc>,
}

impl UserDirEntry {
    pub fn display_name(&self) -> String {
        let trimmed = self.full_name.trim();
        if trimmed.is_empty() {
            self.employee_code.clone()
        } else {
            trimmed.to_string()
        }
    }

    pub fn has_permission(&self, perm: Permission) -> bool {
        self.is_admin
            || self
                .permissions
                .iter()
                .any(|p| p == "*" || p == perm.as_str())
    }

    pub fn can_work_tasks(&self) -> bool {
        self.active
            && (self.has_permission(Permission::TasksWork)
                || self.has_permission(Permission::TasksManage))
    }

    /// JSON representation compatible with WebAdmin `UserModel.fromJson`.
    pub fn to_webadmin_json(&self) -> serde_json::Value {
        serde_json::json!({
            "id": self.web_id,
            "uuid": self.uuid,
            "username": self.employee_code,
            "name": self.display_name(),
            "email": self.email,
            "department": self.department_name,
            "group_name": self.department_name,
            "status": if self.active { 1 } else { 0 },
            "is_admin": self.is_admin,
            "is_super_admin": self.is_super_admin,
            "it_duty_eligible": self.it_duty_eligible,
            "permissions": self.permissions,
            "created_at": self.created_at,
        })
    }
}

pub fn hospital_offset() -> chrono::FixedOffset {
    chrono::FixedOffset::east_opt(7 * 3600).expect("UTC+7 offset is valid")
}

pub fn monday_of_week(date: chrono::NaiveDate) -> chrono::NaiveDate {
    use chrono::Datelike;
    let days_from_mon = date.weekday().num_days_from_monday() as i64;
    date - chrono::Duration::days(days_from_mon)
}

pub fn default_compensatory_date(start_utc: DateTime<Utc>) -> String {
    use chrono::{Datelike, Weekday};
    let local_date = start_utc.with_timezone(&hospital_offset()).date_naive();
    let add_days = match local_date.weekday() {
        Weekday::Fri => 3,
        Weekday::Sat => 2,
        _ => 1,
    };
    (local_date + chrono::Duration::days(add_days))
        .format("%Y-%m-%d")
        .to_string()
}

pub fn parse_hhmm(raw: &str) -> Option<(u32, u32)> {
    let trimmed = raw.trim();
    if trimmed.len() != 5 {
        return None;
    }
    let (h, m) = trimmed.split_once(':')?;
    if h.len() != 2 || m.len() != 2 {
        return None;
    }
    let hour: u32 = h.parse().ok()?;
    let min: u32 = m.parse().ok()?;
    if hour > 23 || min > 59 {
        return None;
    }
    Some((hour, min))
}

pub async fn load_user_directory(
    store: &DataStore,
) -> Result<HashMap<Uuid, UserDirEntry>, AppError> {
    let mut map = HashMap::new();
    match store {
        DataStore::Memory(mem) => {
            for u in mem.webadmin_list_users().await {
                map.insert(
                    u.id,
                    UserDirEntry {
                        uuid: u.id,
                        web_id: i64::from(u.legacy_id),
                        employee_code: u.employee_code,
                        full_name: u.full_name,
                        email: u.email,
                        department_name: u.department_name,
                        active: u.status == AccountStatus::Active,
                        it_duty_eligible: u.it_duty_eligible,
                        is_admin: u.role.is_admin(),
                        is_super_admin: u.is_super_admin,
                        permissions: u.permissions,
                        created_at: u.created_at,
                    },
                );
            }
        }
        DataStore::Postgres(pool) => {
            let rows = sqlx::query(
                r#"SELECT u.id,
                          COALESCE(u.legacy_remote_user_id, 0)::BIGINT AS web_id,
                          u.employee_code,
                          u.full_name,
                          COALESCE(u.email, '') AS email,
                          COALESCE(d.name, '') AS department_name,
                          u.role,
                          COALESCE(u.is_super_admin, FALSE) AS is_super_admin,
                          u.status,
                          COALESCE(u.it_duty_eligible, FALSE) AS it_duty_eligible,
                          p.permissions AS pos_permissions,
                          u.created_at
                   FROM users u
                   LEFT JOIN departments d ON d.id = u.department_id
                   LEFT JOIN positions p ON p.id = u.position_id
                   WHERE u.status <> 'deactivated'"#,
            )
            .fetch_all(pool)
            .await
            .map_err(|e| AppError::Internal(e.to_string()))?;

            for r in rows {
                let uuid: Uuid = r.get("id");
                let role_raw: String = r.get("role");
                let role = UserRole::from_db_str(&role_raw);
                let is_admin = role.is_admin();
                let emp_code: String = r.get("employee_code");
                let web_id: i64 = r.get("web_id");
                let is_super_admin = is_admin
                    && (r.get::<bool, _>("is_super_admin")
                        || emp_code.eq_ignore_ascii_case("ADMIN001")
                        || web_id == 1);
                let status_raw: String = r.get("status");
                let active = status_raw.eq_ignore_ascii_case("active");
                let perms_json: Option<serde_json::Value> = r.try_get("pos_permissions").ok();
                let permissions = if is_admin {
                    vec!["*".to_string()]
                } else {
                    perms_json
                        .as_ref()
                        .map(|v| {
                            parse_permissions_json(v)
                                .into_iter()
                                .map(|p| p.as_str().to_string())
                                .collect()
                        })
                        .unwrap_or_default()
                };
                map.insert(
                    uuid,
                    UserDirEntry {
                        uuid,
                        web_id,
                        employee_code: emp_code,
                        full_name: r.get("full_name"),
                        email: r.get("email"),
                        department_name: r.get("department_name"),
                        active,
                        it_duty_eligible: r.get("it_duty_eligible"),
                        is_admin,
                        is_super_admin,
                        permissions,
                        created_at: r.get("created_at"),
                    },
                );
            }
        }
    }
    Ok(map)
}

pub fn find_in_directory<'a>(
    dir: &'a HashMap<Uuid, UserDirEntry>,
    reference: &UserRef,
) -> Option<&'a UserDirEntry> {
    match reference {
        UserRef::Uuid(id) => dir.get(id),
        UserRef::Int(web_id) => {
            if *web_id <= 0 {
                return None;
            }
            dir.values().find(|e| e.web_id == *web_id)
        }
    }
}

pub async fn resolve_user_ref(
    store: &DataStore,
    reference: &UserRef,
) -> Result<UserDirEntry, AppError> {
    let dir = load_user_directory(store).await?;
    find_in_directory(&dir, reference)
        .cloned()
        .ok_or_else(|| AppError::BadRequest("Tài khoản nhân viên không tồn tại".to_string()))
}
