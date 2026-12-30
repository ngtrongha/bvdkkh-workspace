//! Hospital IT support ticket submission & WebAdmin SSO handoff URL builder.

use crate::AgentError;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SupportTicket {
    pub device_code: String,
    pub department: String,
    pub requester_name: String,
    pub phone: String,
    pub description: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WebAdminTicketResponse {
    pub ticket: String,
}

pub fn validate_support_ticket(ticket: &SupportTicket) -> Result<(), AgentError> {
    if ticket.device_code.trim().is_empty() {
        return Err(AgentError::InvalidInput("device_code is required".into()));
    }
    if ticket.requester_name.trim().is_empty() {
        return Err(AgentError::InvalidInput(
            "requester_name is required".into(),
        ));
    }
    if ticket.description.trim().len() < 4 {
        return Err(AgentError::InvalidInput(
            "description must be at least 4 characters".into(),
        ));
    }
    Ok(())
}

/// Builds a WebAdmin SSO handoff URL placing the 43-char base64url ticket in the
/// URL `#` fragment so it is never leaked to HTTP access logs or Referer headers.
pub fn build_webadmin_sso_url(base_url: &str, ticket_43char: &str) -> Result<String, AgentError> {
    let trimmed = ticket_43char.trim();
    if trimmed.len() != 43
        || !trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
    {
        return Err(AgentError::InvalidInput(
            "SSO ticket must be 43 base64url characters".into(),
        ));
    }
    Ok(format!(
        "{}/#sso_ticket={}",
        base_url.trim_end_matches('/'),
        trimmed
    ))
}

pub async fn submit_support_ticket(
    client: &reqwest::Client,
    api_base: &str,
    ticket: &SupportTicket,
) -> Result<(), AgentError> {
    validate_support_ticket(ticket)?;
    let url = format!("{}/api/support/ticket", api_base.trim_end_matches('/'));
    client
        .post(url)
        .json(ticket)
        .send()
        .await?
        .error_for_status()?;
    Ok(())
}
