# Communications setup

This guide covers the owner email and WhatsApp Cloud API setup in the Flutter
app and the authenticated API.

## WhatsApp Cloud API prerequisites

1. Use a Meta Business Portfolio that owns or has access to the business phone
   number. In Meta Business Manager, complete business verification if Meta
   requires it for your account.
2. In Meta for Developers, create a business app and add the official
   **WhatsApp** product.
3. Add a phone number in WhatsApp Manager. Complete the phone-number and
   display-name verification steps. Record the **Phone Number ID** and
   **WhatsApp Business Account ID (WABA ID)** shown by Meta.
4. Create a system user in Business Settings and grant it access to the
   WhatsApp account. Generate a long-lived system-user access token with
   `whatsapp_business_management` and `whatsapp_business_messaging`.
   Treat the token as a password; do not paste it into tickets, logs, or source
   control.
5. In the Meta app dashboard, open **App settings > Basic** and copy the app
   secret for server configuration. Choose a separate, random webhook verify
   token and configure the same value in the app and in Meta.

## Server configuration

Set these platform environment variables in the API deployment:

| Variable | Purpose |
| --- | --- |
| `WHATSAPP_APP_SECRET` | Validates Meta's `X-Hub-Signature-256` webhook header. |
| `WHATSAPP_WEBHOOK_VERIFY_TOKEN` | Shared value for Meta's webhook verification handshake. |

Keep both values in the deployment secret manager. They are platform-level
secrets; never include their values in logs or source control. The owner's
WABA ID, phone-number ID, API version, and access token are stored in that
organization's encrypted integration record, not in environment variables.

The API must be reachable over HTTPS from Meta. Its webhook URL is:

```text
https://<api-host>/api/v1/webhooks/whatsapp
```

In the Meta app's WhatsApp webhook configuration, use that URL and the exact
`WHATSAPP_WEBHOOK_VERIFY_TOKEN` value, then subscribe to the `messages` field.

## Connect and verify an owner's account

Use an authenticated owner/admin session with `integrations.manage`:

1. Configure the integration:

   ```http
   PUT /api/v1/integrations/communications/whatsapp
   Content-Type: application/json
   ```

   ```json
   {
     "wabaId": "<WABA ID>",
     "phoneNumberId": "<Phone Number ID>",
     "apiVersion": "v21.0",
     "accessToken": "<system-user access token>"
   }
   ```

   Omit `accessToken` only when updating an existing connection and retaining
   its saved token. The API does not return the token.

2. Verify the saved credentials:

   ```http
   POST /api/v1/integrations/communications/whatsapp/test
   ```

   This is verification-only: the API reads the configured phone number from
   Meta and **does not send a WhatsApp message**.

3. Submit the application's two utility templates:

   ```http
   POST /api/v1/integrations/communications/whatsapp/templates/submit
   ```

   The templates are `oaktree_tenant_welcome` and
   `oaktree_rent_reminder`, in English. Meta can take time to review them.
   Check their status in WhatsApp Manager, then synchronize the statuses:

   ```http
   POST /api/v1/integrations/communications/whatsapp/templates/sync
   ```

   The owner Communication Setup card also displays each saved approval
   status. Delivery is skipped until the corresponding template is `APPROVED`.

4. Enable the desired WhatsApp notification options in notification settings
   only after tenant consent and templates are ready. A tenant must have
   WhatsApp consent recorded, must not have opted out, and must have a valid
   phone number. Incoming `STOP` or `UNSUBSCRIBE` text opts the tenant out.

The authenticated `GET /api/v1/integrations/communications` response includes
the WhatsApp connection state and each saved template's approval status.

## Verification and production readiness

The `/whatsapp/test` endpoint intentionally sends no message. After credentials
are verified, templates are approved, the webhook is configured, a tenant has
given consent, and an owner enables the relevant setting, a normal qualifying
welcome or rent-reminder event can enqueue a real message. Confirm delivery in
the notification log and verify that Meta webhook events update sent,
delivered, and read states.

Disconnecting the integration removes the encrypted token from the stored
record. Do not use real tenants for initial validation.

## Email setup

Email remains configured per organization through **Communication Setup** in
the owner panel. Supply the organization's SMTP server settings, save them,
and use **Send test email** to validate delivery. Tenant-facing notifications
use the organization's connected SMTP integration; authentication, invites,
and intake email continue to use the platform SMTP configuration.
