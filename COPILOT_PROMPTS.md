# Copilot prompts - Oak Tree Homes communications (WhatsApp + email)

How to use: paste "SHARED CONTEXT" first in a new Copilot chat, then ONE prompt below.
Run the prompts in order. Finish and review each before starting the next.
Razorpay is deliberately NOT part of any of these prompts (separate later phase).

What is already written for you (copy into the repo, keep the paths):
- step1_communication_integrations.zip  -> integrations backend (encrypted SMTP settings, test email)
- step2_domain_modules.zip              -> pure, already-tested helpers in
  apps/api/src/communications/domain/ (phone normalisation, India-time reminder schedule,
  rupee/date formatting, HTML email templates, WhatsApp template specs + payload builder,
  idempotency keys). Reuse these. Do not rewrite them.

---------------------------------------------------------------------
## SHARED CONTEXT (paste at the start of every chat)
---------------------------------------------------------------------
```text
You are working in an EXISTING monorepo: apps/api (NestJS 11, Prisma 7, PostgreSQL, BullMQ,
nodemailer) and apps/app (Flutter, Riverpod, GoRouter, Dio, package material_ui).
This is an update to a live app. Preserve all existing behaviour. Do not create duplicate
services, tables, queues or endpoints. Do not redesign unrelated screens.

Facts about the codebase (verify them before relying on them):
- Prisma client is imported from '../prisma/generated-prisma'. Every tenant-data table has
  organizationId; services filter by it explicitly. Org context: TenantContextService.current();
  user id: request.authUserId. Permissions: PERMISSION_CATALOG in
  src/authorization/permission-catalog.ts, enforced with @RequirePermission('key',
  {propertyIdSource}). The seed (prisma/seed.ts) grants catalog keys to system roles.
- Audit: prisma.auditEvent.create({organizationId, propertyId?, actorUserId, action, entityType,
  entityId, reason?, metadata}). Existing errors: AppException + AppErrorCode.
- Email today: EmailVerificationService (src/auth/email-verification.service.ts) uses ONE platform
  SMTP from env vars, text only. It stays for auth/invites/intake mail. Tenant-facing mail must use
  the owner's own SMTP via OrgMailerService / IntegrationsService.getUsableEmailSettings(orgId)
  (added in "Step 1").
- Queues: BullModule.forRoot lives in BillingModule. Existing queues: rent-invoices (daily 02:00
  cron), google-sheet-intake, intake-notifications. Cron patterns there have no timezone; do not
  change them. New jobs must use tz 'Asia/Kolkata'.
- Billing: BillingService.createAllocationInvoices (called when an allocation is created),
  runRentCatchup (daily), private createRentInvoice. Invoice.dueAt is a UTC calendar day
  (= rent period start). Outstanding amount = invoice.totalPaise minus net LedgerEntry rows
  (IN minus OUT), computed by private invoiceBalance. Never use Payment rows for balances.
  Statuses that may be reminded: ISSUED, PARTIALLY_PAID, OVERDUE (never PAID/CANCELLED/DRAFT).
- Welcome data (room, bed, move-in date) only exists once an allocation exists.
  TenantService.create makes a tenant WITHOUT an allocation. Intake approval
  (IntakeService.approveTransaction) creates tenant + allocation in one DB transaction, then queues
  an existing plain "application approved" email AFTER commit (keep that).
- Existing manual reminder: TenantService.sendRentPaymentReminder (POST /tenants/:id/payment-reminder,
  permission invoice.manage, writes audit 'tenant.payment_reminder.sent'). Keep the endpoint contract.
- Flutter: Owner/Admin navigation is the OwnerPanelSection enum in
  lib/features/owner_admin/owner_admin_screen.dart (label, icon, required permission) + a branch in
  _sectionBody. API access: OwnerAdminApi(ref.read(dioProvider)). Permissions: session.can(...) and
  PermissionGate. Each owner_admin section has a widget test in test/features/owner_admin/.

Hard rules:
1. Never log, return or store in plain text any SMTP password, Meta token or app secret.
2. Enqueue notifications only AFTER the business transaction commits. A failed email/WhatsApp must
   never fail or roll back invoice creation, allocation, intake approval or payments.
3. Every notification has an idempotency key (use domain/idempotency.ts) enforced by a unique index.
4. Respect organization and property scope on every query and endpoint.
5. Do not claim anything is tested or live unless you actually ran it. Report real command output.
6. Make the smallest change that works; match existing code style (NestJS modules, DTO validation,
   AppException errors).
```

---------------------------------------------------------------------
## PROMPT 0 - Apply and verify what is already written
---------------------------------------------------------------------
```text
Goal: integrate two already-written bundles into apps/api and make them build and pass, WITHOUT
changing their behaviour.

1. Copy step1_communication_integrations.zip contents and step2_domain_modules.zip contents into the
   repo at the same relative paths. Where a file already exists (schema.prisma, app.module.ts,
   permission-catalog.ts, app-error-codes.ts) MERGE my additions instead of overwriting; show me the diff.
2. In apps/api run, and show full output of each:
   npm run prisma:generate
   npx prisma migrate diff --from-migrations prisma/migrations --to-schema prisma/schema.prisma --exit-code
     (migration 20261214150000_communication_integrations was hand-written. If the diff reports
      differences, fix the migration SQL so it matches the schema exactly; do not change the schema.)
   npm run prisma:migrate:deploy (local dev DB only)
   npm run prisma:seed
   npm run build
   npm test
   npm run lint
3. Fix only real compile/lint/test errors, with minimal edits. Do not refactor.
4. Add COMMUNICATIONS_ENCRYPTION_KEY (and optional COMMUNICATIONS_ENCRYPTION_KEY_VERSION,
   COMMUNICATIONS_ALLOW_PRIVATE_SMTP for local mail-catcher use) to .env.example / README / Dockerfile
   docs wherever other env vars are documented. Generate a dev key with:
   node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
5. Write an integration test (same style as the existing *.integration.spec.ts files) for the
   integrations endpoints: owner can PUT/GET email settings; GET never contains the password or
   ciphertext; a user without integrations.manage gets 403; org A cannot read org B's settings; a
   private SMTP host (127.0.0.1, 169.254.169.254) is rejected unless COMMUNICATIONS_ALLOW_PRIVATE_SMTP=true.
   Mock the SMTP transport; do not send real mail.
6. Report: commands run, pass/fail, files changed, anything you could not run.
```

---------------------------------------------------------------------
## PROMPT 1 - Notification log, settings, consent, queue, email pipeline
---------------------------------------------------------------------
```text
Goal: build the notification backbone for EMAIL, reusing the tested helpers in
src/communications/domain/. No WhatsApp yet, no Razorpay.

A. Prisma (one new migration, additive only):
   - enums: NotificationType (TENANT_WELCOME, RENT_INVOICE, RENT_REMINDER, TEST),
     NotificationStatus (QUEUED, SENDING, SENT, DELIVERED, READ, FAILED, SKIPPED, CANCELLED).
     (NotificationChannel already exists.)
   - model NotificationLog: id, organizationId, propertyId?, tenantId?, invoiceId?, allocationId?,
     channel, type, status (default QUEUED), recipient, templateName?, params Json?,
     idempotencyKey, providerMessageId?, attempts Int default 0, failureCode?, failureReason?,
     skipReason?, queuedAt, lastAttemptAt?, sentAt?, deliveredAt?, readAt?, retriedByUserId?,
     createdAt, updatedAt. UNIQUE(organizationId, idempotencyKey). Indexes on
     (organizationId,status,createdAt), (organizationId,propertyId,createdAt),
     (organizationId,tenantId,createdAt), (organizationId,invoiceId), (providerMessageId).
     Composite FKs to Property/Tenant using (id, organizationId) exactly like Lead/Complaint do.
   - model NotificationSetting: organizationId, propertyId? (null = org default, otherwise a
     per-property override), emailWelcomeEnabled, emailRentInvoiceEnabled, emailRentReminderEnabled,
     whatsappWelcomeEnabled, whatsappRentReminderEnabled (all default false), reminderOffsetsDays Int[]
     default {3}, sendHour Int default 10, timezone default 'Asia/Kolkata', paymentInstructions String?
     (plain text shown in emails until online payment exists). Add a partial unique index
     UNIQUE(organizationId) WHERE propertyId IS NULL in the migration SQL, plus
     UNIQUE(organizationId, propertyId).
   - Tenant: add whatsappConsentAt DateTime?, whatsappConsentSource String?, whatsappOptedOutAt
     DateTime?, emailOptedOutAt DateTime?.
   - Add permissions notifications.view and notifications.retry to PERMISSION_CATALOG (owner_admin gets
     them via the seed; also give 'manager' notifications.view). Make them property-scoped.
   Verify migration with `prisma migrate diff` as in Prompt 0.

B. NestJS (extend the existing CommunicationsModule, do not create a second one):
   - NotificationsService.enqueue({organizationId, propertyId, tenantId, invoiceId?, allocationId?,
     channel, type, idempotencyKey, payload}) : inserts NotificationLog (QUEUED) relying on the unique
     index (catch the unique violation and return the existing row = idempotent), then adds a BullMQ job
     to a NEW queue 'communications' with attempts 5, exponential backoff, removeOnComplete/Fail 200.
     Wrap so that any failure here is logged and swallowed by callers; it must never throw into
     billing/allocation/intake code.
   - CommunicationsProcessor (@Processor('communications')): loads the log row, re-checks everything at
     send time: integration CONNECTED, the relevant NotificationSetting flag on, tenant active, tenant not
     opted out (emailOptedOutAt), allocation ACTIVE (for rent), invoice still in ISSUED/PARTIALLY_PAID/
     OVERDUE for rent emails/reminders. If a check fails mark SKIPPED with skipReason (not FAILED).
     Renders with domain/email-templates.ts + formatRupees/formatUtcDay, sends via OrgMailerService using
     IntegrationsService.getUsableEmailSettings. Outstanding amount must come from a NEW read-only,
     exported BillingService method (e.g. getInvoiceOutstandingPaise(organizationId, invoiceId)) that
     reuses the existing ledger-based invoiceBalance logic. Do not duplicate the balance maths.
     Temporary failures (network/timeouts/4xx-429-like SMTP temp errors) -> throw so BullMQ retries and
     increment attempts; permanent failures (auth/recipient rejected) -> FAILED with failureCode/
     failureReason and no retry. Update status/sentAt/providerMessageId. Never include secrets in logs.
   - NotificationSettingsService + controller: GET/PUT /notification-settings (org default) and
     /notification-settings/properties/:propertyId (override). Permission integrations.manage. Validate
     reminderOffsetsDays with domain/reminder-schedule.sanitizeOffsets; sendHour 0-23. Audit every change.
   - NotificationLogController: GET /notifications (paginated like other list endpoints, filters:
     status, channel, type, propertyId, tenantId, invoiceId) requires notifications.view and must respect
     property assignment scope; POST /notifications/:id/retry requires notifications.retry, only for
     FAILED/SKIPPED rows, creates no duplicate (re-queues the same row), audits.
   - Tenant consent: add fields to tenant DTOs/read models and an endpoint
     PATCH /tenants/:id/communication-preferences {whatsappConsent?: boolean, emailOptOut?: boolean}
     (permission tenant.update, property-scoped, audited, sets whatsappConsentAt/Source='manual_by_staff'
     or whatsappOptedOutAt). Opt-out wins over consent.

C. Tests (match existing jest + integration spec style): idempotent enqueue (same key twice -> one row,
   one job), SKIPPED paths (integration off, setting off, opted out, invoice paid, allocation ended),
   permanent vs temporary failure handling, retry endpoint authorisation and no-duplicate behaviour,
   property-scope isolation on GET /notifications, cross-organization isolation.
D. Report exactly what you ran and the results.
```

---------------------------------------------------------------------
## PROMPT 2 - Wire the triggers (welcome email, rent email, reminders, manual resend)
---------------------------------------------------------------------
```text
Goal: connect the existing business events to NotificationsService (EMAIL only). Smallest possible
edits to existing services; all enqueues happen AFTER commit and are wrapped so they cannot throw.

1. Welcome email. Trigger = the tenant's FIRST allocation, not tenant creation:
   - Manual path: after AllocationService.create commits (around line 145 of allocation.service.ts).
   - Intake path: after IntakeService.approve commits, next to the existing queueReviewNotification
     call. Keep the existing "application approved" email as is.
   Only enqueue if the tenant has no earlier allocation; idempotencyKey =
   notificationKey.tenantWelcome('EMAIL', tenantId). Data: tenant name, property name, room name, bed
   name (via bed->room->floor->building->property), move-in = allocation.startedAt (formatIstDate),
   expected move-out = allocation.expectedMoveOutDate if set, business name = Organization.name.
2. Rent invoice email. When a RENT invoice becomes ISSUED (new invoice from runRentCatchup,
   createAllocationInvoices, or DRAFT->ISSUED if that transition exists - find it and tell me where),
   enqueue RENT_INVOICE with notificationKey.rentInvoice(invoiceId). Collect the new invoice ids inside
   the transaction and enqueue only after it commits. Do not slow runRentCatchup: enqueue only, never
   send inline.
3. Scheduled reminders. New repeatable job on the 'communications' queue, pattern '0 * * * *', tz
   'Asia/Kolkata', jobId 'rent-reminder-scan'. For each active organization with any reminder flag
   enabled, for each property (apply NotificationSetting override over org default), find RENT invoices
   in ISSUED/PARTIALLY_PAID/OVERDUE for tenants with ACTIVE allocations, compute
   reminderOffsetsDue(invoice.dueAt, offsets, now, sendHour) from domain/reminder-schedule.ts, and
   enqueue RENT_REMINDER with notificationKey.rentReminder('EMAIL', invoiceId, offset). Page through
   results; no unbounded queries. Do not send for PAID/CANCELLED/DRAFT, ended allocations or inactive tenants.
4. Manual resend. Re-point TenantService.sendRentPaymentReminder to NotificationsService with
   notificationKey.manualReminder('EMAIL', invoiceId, <request uuid>). Keep the same route, permission,
   response shape and audit event. If the owner has no connected email integration, return a clear 400
   ("Connect your business email in Communication Setup") instead of silently using platform SMTP.
5. Tests: welcome sent once per tenant even if a second allocation is created; welcome not enqueued
   when the transaction rolls back; scan sends exactly once per invoice+offset across repeated hourly
   runs; scan respects sendHour in IST (freeze time); paid invoice between enqueue and send => SKIPPED;
   manual resend works and appears in NotificationLog; billing/allocation/intake still succeed when
   enqueue throws.
6. Report what you ran. Do not modify existing cron patterns or unrelated queues.
```

---------------------------------------------------------------------
## PROMPT 3 - WhatsApp Cloud API
---------------------------------------------------------------------
```text
Goal: add the WhatsApp channel using the OFFICIAL Meta WhatsApp Business Cloud API only. No unofficial
libraries or browser automation.

A. Credentials (first version = owner pastes their own credentials; no Embedded Signup yet):
   Extend IntegrationsService/controller (same encrypted storage as email, channel WHATSAPP):
   PUT /integrations/communications/whatsapp {wabaId, phoneNumberId, accessToken?, apiVersion
   (default v21.0, validate ^v\d+\.\d+$)}; POST .../whatsapp/test {to: phone}; DELETE .../whatsapp.
   Store wabaId/phoneNumberId/apiVersion in config; access token encrypted in secretsEncrypted.
   "Test"/"verify" calls GET https://graph.facebook.com/{ver}/{phoneNumberId}?fields=display_phone_number,
   verified_name,quality_rating,code_verification_status with the token, stores displayName
   (verified_name), fromAddress (display number), status CONNECTED/ERROR, and returns a safe view. Use
   timeouts and map Graph errors (code 190 = invalid/expired token, 100 = bad id, 4/80007 = rate limit)
   to clear owner-facing messages. Never return or log the token.
B. Templates. Use WHATSAPP_TEMPLATES from domain/whatsapp-templates.ts as the source of truth. Add model
   WhatsAppTemplate (organizationId, type, name, language, category, status enum
   DRAFT/PENDING/APPROVED/REJECTED/PAUSED/DISABLED, metaTemplateId?, rejectionReason?, lastSyncedAt,
   UNIQUE(organizationId,type) and UNIQUE(organizationId,name,language)).
   Endpoints (permission integrations.manage): POST /integrations/communications/whatsapp/templates/submit
   (creates the two templates in the owner's WABA via POST /{wabaId}/message_templates with the spec's
   name/language/category/body + body_text examples; handle "already exists"), and
   POST .../templates/sync (GET /{wabaId}/message_templates?name=..., updates status/rejection reason).
   A message may only be sent when the template row is APPROVED.
C. Sending. WhatsAppClient.sendTemplate(settings, payload) -> POST /{phoneNumberId}/messages with
   buildTemplatePayload(...). Extend CommunicationsProcessor for channel WHATSAPP: re-check at send time:
   integration CONNECTED, template APPROVED, setting flag on, tenant has whatsappConsentAt and no
   whatsappOptedOutAt, phone normalises via normalizeToE164 (else SKIPPED 'invalid_phone'), tenant/
   allocation/invoice state as for email. Store provider message id (wamid) from the response. Temporary
   errors (HTTP 5xx, 429, Graph codes 4/80007/131016) retry via BullMQ; permanent ones
   (131026 undeliverable, 131047 re-engagement, 132000 series param mismatch, 132001 template missing,
   190 token) -> FAILED with failureCode. Also enqueue WHATSAPP welcome and WHATSAPP rent reminders at
   the same trigger points as email (reusing Prompt 2 code; separate idempotency keys per channel).
   The rent reminder template currently carries NO payment link: params are tenant name, property name,
   outstanding amount, invoice number, due date.
D. Meta webhook: GET /webhooks/whatsapp handles hub.mode=subscribe verification using
   WHATSAPP_WEBHOOK_VERIFY_TOKEN (env, constant-time compare) and echoes hub.challenge. POST
   /webhooks/whatsapp verifies X-Hub-Signature-256 = sha256 HMAC of the RAW request body with
   WHATSAPP_APP_SECRET (env; enable rawBody in main.ts only for this route if needed; constant-time
   compare), rejects bad signatures with 401, and always returns 200 quickly for valid ones. Handle
   entry[].changes[].value.statuses[] (sent/delivered/read/failed): find NotificationLog by
   providerMessageId, only move status forward (SENT < DELIVERED < READ), set timestamps, store error
   code/title on failed. Handle inbound messages minimally: if text is STOP/UNSUBSCRIBE (case-insensitive)
   set Tenant.whatsappOptedOutAt for the matching normalised phone within that organization (match via
   phone_number_id -> organization), audit it. Ignore everything else. Must be idempotent for repeated
   deliveries. Unauthenticated route: no session guard, signature is the protection, add basic rate
   limiting like the existing public guards.
E. Environment variables to document: WHATSAPP_APP_SECRET, WHATSAPP_WEBHOOK_VERIFY_TOKEN (platform
   level, from the Meta app). Per-owner WABA ID/phone number ID/token live in the encrypted integration
   row, not env.
F. Write docs/communications-setup.md for owners AND for you: Meta Business Manager setup, creating the
   app, adding the WhatsApp product, phone number + display name verification, permanent system-user
   access token with whatsapp_business_management and whatsapp_business_messaging, webhook URL + verify
   token + subscribing to the "messages" field, template submission/approval, test message steps.
G. Tests with Graph API and webhook payloads mocked (no real calls): signature verification (valid,
   invalid, missing, tampered body), verify handshake, status progression never goes backwards, STOP
   opt-out, consent/opt-out/invalid-phone/unapproved-template => SKIPPED, retry vs permanent classification,
   token never present in any response or log output.
H. Report what you ran. State clearly that nothing has been sent through real Meta until I configure it.
```

---------------------------------------------------------------------
## PROMPT 4 - Flutter: Communication Setup + status in existing screens
---------------------------------------------------------------------
```text
Goal: add the owner-facing UI in apps/app, following existing patterns. Do not redesign any other tab.

1. New OwnerPanelSection value `communication` ('Communication', an appropriate Icons.* e.g.
   Icons.forum_outlined, permission 'integrations.manage') in owner_admin_screen.dart, plus a branch in
   _sectionBody returning a new CommunicationSetupSection. Put the code in
   lib/features/owner_admin/communication_setup_section.dart. Use OwnerAdminApi (get/put/post/delete)
   and PermissionGate; reuse shared widgets (StatusChip, ErrorState, LoadingState, ConfirmReasonDialog,
   friendly error mapper) and the existing responsive layout conventions (works at phone width).
2. Screen content ("Business Communication Setup"), driven by GET /integrations/communications:
   - If encryptionConfigured is false, show a clear banner "Secure storage is not configured on the
     server" and disable the connect forms.
   - WhatsApp card: status chip (Not connected / Pending / Connected / Error), display number, business
     name, template approval status (from the templates endpoints), lastError. Button "Connect WhatsApp
     Business" opens a form: WABA ID, Phone Number ID, Access token (obscured, never shown again after
     save), API version. Buttons: Verify connection, Send test message, Submit templates, Refresh template
     status, Disconnect (with confirmation).
   - Email card: sender name, from email, SMTP host, port, "Use SSL/TLS (port 465)" switch, username,
     password (obscured; placeholder "Saved - leave blank to keep" when hasPassword). Buttons: Save,
     Send test email, Disconnect.
   - Automation preferences (GET/PUT /notification-settings): switches for WhatsApp rent reminders,
     WhatsApp welcome, Email welcome, Email rent invoice, Email rent reminders; reminder days (chips such
     as "3 days before", "On due date", "2 days after"; max 5), send time hour (India time), payment
     instructions text. A switch is disabled with the reason "Available after connection" until its
     channel is CONNECTED (and, for WhatsApp, template APPROVED). Payment confirmation switches are shown
     disabled with "Coming with online payments".
   - Delivery log: paginated list from GET /notifications (channel, type, tenant, status chip, time,
     failure reason) with a Retry action on FAILED/SKIPPED rows when session.can('notifications.retry').
   Never display or keep tokens/passwords in state after a successful save.
3. Tenant screens: in the tenant profile/edit area add "WhatsApp notifications consent" and "Email
   opt-out" switches calling PATCH /tenants/:id/communication-preferences (visible with tenant.update).
   Show the tenant's last notification statuses from GET /notifications?tenantId=.
4. Invoices & Payments: add a small "Last reminder" column/field and a "Notification history" action in
   the invoice detail using GET /notifications?invoiceId=. Keep the existing Send Payment Reminder flow;
   surface the new 400 message ("Connect your business email...") through the friendly error mapper.
5. Tests: add widget tests following test/features/owner_admin/support_tickets_section_test.dart style
   with a fake Dio: section hidden without integrations.manage; status chips render for each state;
   password/token fields are obscured and cleared after save; switches disabled until connected; retry
   button only with notifications.retry; error states render. Run `flutter analyze` and `flutter test`
   and show the real output.
6. Report files changed and the command results.
```

---------------------------------------------------------------------
## PROMPT 5 - Final verification and handover report
---------------------------------------------------------------------
```text
Goal: verify the whole communications feature set and produce an honest handover.

1. Run in apps/api: prisma generate, migrate diff (no drift), build, lint, unit tests, integration
   tests. Run in apps/app: flutter analyze, flutter test. Paste real results; list any failures you could
   not fix and why.
2. Security review checklist - verify by reading code/tests and report pass/fail for each:
   secrets never in responses/logs/audit metadata; AAD-bound encryption; SMTP host SSRF guard; webhook
   signature checks use raw body + constant-time compare; webhooks are idempotent; every query filters by
   organizationId (and property scope where applicable); notification enqueue cannot break billing,
   allocation or intake; opt-out is honoured at SEND time; no PAID/CANCELLED/DRAFT invoice reminders.
3. Produce docs/communications-handover.md containing: files changed, migrations added, APIs added or
   modified, every environment variable (name, purpose, example format, where to get it), Meta and SMTP
   setup steps, the two WhatsApp templates to approve (name, category, language, exact body, example
   values), what was actually tested vs not tested, and remaining manual steps.
4. Do not state that WhatsApp or email "works in production". Say what is verified by automated tests
   with mocks and what still needs a real-account smoke test, and give that smoke-test checklist
   (connect email -> test email; connect WhatsApp -> test message; create allocation -> welcome email +
   WhatsApp; generate/issue invoice -> invoice email; advance clock or set offset 0 -> reminder; reply STOP
   -> opt-out recorded; retry a failed notification).
```

---------------------------------------------------------------------
## LATER (separate phase, do not start yet): Razorpay
---------------------------------------------------------------------
The repo already has PaymentOrder, ProviderEvent, PaymentAttempt, Payment, an append-only LedgerEntry,
Receipt and Refund built on Razorpay Orders. When you are ready, decide whether to use Payment Links
(store link id/url on a small PaymentLink table tied to PaymentOrder/Invoice) or keep Orders, then ask me
for a dedicated prompt. Payment-confirmation email/WhatsApp will reuse the same notification pipeline and
fire only from the verified webhook after the ledger entry is committed.
