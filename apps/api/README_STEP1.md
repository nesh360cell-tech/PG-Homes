# Step 1 - Communication integrations backend (email first)

Status: WRITTEN. Only the pure-logic specs were executed (13 passed, in a
sandbox without the project's dependencies). Nothing here has been compiled
against the real NestJS/Prisma project, run against a database, or called a
real SMTP server. Run the checks below before relying on it.

## Files
New (apps/api/src/communications/):
- communications.module.ts
- crypto/secret-box.ts (+ .spec.ts), crypto/secret-box.service.ts
- email/smtp-host-guard.ts (+ .spec.ts), email/smtp-error.ts, email/org-mailer.service.ts
- dto/integrations.dto.ts
- integrations/integrations.service.ts, integrations/integrations.controller.ts
New migration: prisma/migrations/20261214150000_communication_integrations/migration.sql
Modified: prisma/schema.prisma, src/app.module.ts,
          src/authorization/permission-catalog.ts, src/common/app-error-codes.ts

## API (all require `integrations.manage`, which owner_admin receives)
- GET    /api/v1/integrations/communications        status of email + whatsapp (no secrets)
- PUT    /api/v1/integrations/communications/email   save SMTP settings (password optional on update)
- POST   /api/v1/integrations/communications/email/test   body: { "to"?: email }
- DELETE /api/v1/integrations/communications/email   disconnect and erase stored password

## Environment variables
- COMMUNICATIONS_ENCRYPTION_KEY (required): 32 bytes, 64 hex chars or base64.
  Generate: `node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"`
  Back it up; losing it makes stored SMTP passwords unreadable (owners re-enter them).
- COMMUNICATIONS_ENCRYPTION_KEY_VERSION (optional, default 1)
- COMMUNICATIONS_ALLOW_PRIVATE_SMTP (optional, dev only): `true` lets the SMTP host be a
  private/localhost address (e.g. a local mail catcher). Leave unset in production.

## Run before using
1. Copy files into your repo, keeping paths.
2. `cd apps/api && npm run prisma:generate`
3. Verify the hand-written migration matches the schema (should print no changes):
   `npx prisma migrate diff --from-migrations prisma/migrations --to-schema prisma/schema.prisma --exit-code`
   (needs a shadow DB URL per your prisma.config.ts). If it differs, prefer the generated SQL.
4. `npm run prisma:migrate:deploy` then `npm run prisma:seed` (the seed grants the new
   permission to owner_admin; the owner must sign in again to receive it).
5. `npm run build && npm test`
6. Manual: PUT email settings, POST test, confirm the mail arrives, check AuditEvent rows
   and that no response contains the password.

## Behaviour notes
- Passwords are AES-256-GCM encrypted, bound to organization + channel; never returned.
- SMTP host must resolve to a public address (SSRF guard); connections go to the vetted IP
  with TLS servername set to the host; STARTTLS is required when `secure` is false.
- Test emails are rate-limited (15 s) per organization.
- Platform mail (sign-in codes, invitations, intake) still uses EmailVerificationService.
- IntegrationsService.getUsableEmailSettings(orgId) is the hook later steps use; it returns
  null unless the email channel is CONNECTED.
