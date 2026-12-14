# PG / Hostel SaaS

Monorepo for the Flutter hostel management application and NestJS API.

## Structure

- `apps/app`: Flutter client scaffold for Windows, macOS, Linux, Android, and iOS
- `apps/api`: NestJS REST API, available under `/api/v1`
- `docs/blueprint.md`: architecture and domain rules
- `docker-compose.yml`: PostgreSQL and Redis development services

## Prerequisites

- Node.js `^20.19`, `^22.12`, or `>=24` (Prisma 7 supported releases)
- npm
- Docker with Docker Compose
- Flutter stable SDK; see [`apps/app/README.md`](./apps/app/README.md) for
  platform toolchain requirements and run instructions

## Setup

1. Copy the environment template:

   ```sh
   cp .env.example .env
   ```

   On Windows PowerShell:

   ```powershell
   Copy-Item .env.example .env
   ```

2. Replace the example password and database credentials in `.env` before
   using the stack outside local development.

   Prisma commands run from the API workspace, so export the root database URL
   in the same shell before generating or applying migrations:

   ```sh
   export DATABASE_URL="$(sed -n 's/^DATABASE_URL=//p' .env)"
   ```

   In Windows PowerShell:

   ```powershell
   $env:DATABASE_URL = (Get-Content .env | Where-Object { $_ -match '^DATABASE_URL=' } | Select-Object -First 1) -replace '^DATABASE_URL=', ''
   ```

3. Start PostgreSQL and Redis. PostgreSQL is published on host port `5433`
   (container port `5432`) so it does not conflict with a PostgreSQL service
   already using the default host port. `DATABASE_URL` in `.env` should use
   `localhost:5433`.

   ```sh
   docker compose up -d
   ```

4. Install workspace dependencies:

   ```sh
   npm install
   ```

5. Generate the Prisma client:

   ```sh
   npm run prisma:generate --workspace=apps/api
   ```

   This is also run automatically before API builds, unit/integration tests,
   demo seeding, and `start:dev`.

6. Apply database migrations:

   ```sh
   npm run prisma:migrate:deploy --workspace=apps/api
   ```

7. Optionally set `SUPER_ADMIN_PASSWORD` to seed a platform super-admin. To
   include the local demo organization, set `SEED_DEMO_DATA=true` for the
   seed command:

   ```sh
   SEED_DEMO_DATA=true npm run prisma:seed --workspace=apps/api
   ```

8. Start the API:

   ```sh
   npm run start:dev
   ```

The API health endpoint is `http://localhost:3000/api/v1/health`.

## Release and maintenance

The API production image builds from the repository root with:

```sh
docker build -f apps/api/Dockerfile -t hostel-api .
```

Provide the normal runtime environment variables to the container, including
`DATABASE_URL` and the required authentication secrets. Apply Prisma migrations
as a deployment step before routing traffic to the API. The CI workflow runs
API lint, unit tests, PostgreSQL integration tests, and build, plus Flutter
analysis, tests, and Android/Windows debug builds.

For `prisma migrate diff --from-migrations`, set `SHADOW_DATABASE_URL` to a
dedicated disposable PostgreSQL database. Do not point it at the production
database.

With the Compose PostgreSQL service running, create a custom-format database
backup from the repository root:

```sh
node scripts/backup-postgres.cjs
```

The script writes a timestamped backup under `backups/` (ignored by Git). It
reads `POSTGRES_USER` and `POSTGRES_DB` from the running Compose service, so it
uses the same configured database and account as that container.

Every HTTP response includes an `X-Correlation-ID`. A valid supplied ID is
preserved; otherwise the API generates one. Request completion and unexpected
server-error logs include that ID, request method/path, and status or error.
Request bodies, query strings, and credentials are not included in access logs.

See [the release verification checklist](./docs/release-checklist.md) for the
blueprint invariants and their test evidence.

## Windows local demo

The demo seed creates one verified Owner/Admin account and sample data for two
properties, their inventory, tenants, allocations, invoices, manual payments,
complaints, visitors, notices, expenses, and audit events. It only runs when
`SEED_DEMO_DATA=true` is set for the seed command.
The demo properties are `OAK TREE HOMES WOMENS PG` (6 floors with 8 rooms per
floor) and `OAK TREE HOMES MENS PG` (5 floors with 8 rooms each, plus a 6th
floor with 4 rooms). Rooms are seeded with 3 or 4 beds; the room's Bed count
field is editable in inventory management.

After Docker Desktop is installed and running, use PowerShell from the
repository root:

```powershell
Copy-Item .env.example .env
$dockerBin = Join-Path $env:LOCALAPPDATA 'Programs\DockerDesktop\resources\bin'
$env:PATH = "$dockerBin;$env:PATH"
$env:DATABASE_URL = (Get-Content .env | Where-Object { $_ -match '^DATABASE_URL=' } | Select-Object -First 1) -replace '^DATABASE_URL=', ''
docker compose up -d
npm install
npm run prisma:generate --workspace=apps/api
npm run prisma:migrate:deploy --workspace=apps/api
$env:SEED_DEMO_DATA = "true"
npm run prisma:seed --workspace=apps/api
Remove-Item Env:SEED_DEMO_DATA
```

In a second PowerShell window, start the API and Flutter client:

```powershell
Set-Location apps\api
npm run start:dev
```

```powershell
Set-Location apps\app
flutter pub get
flutter analyze
flutter run -d windows --dart-define=API_BASE_URL=http://localhost:3000/api/v1
```

For an Android emulator, replace the last command with:

```powershell
flutter run -d <emulator-id> --dart-define=API_BASE_URL=http://10.0.2.2:3000/api/v1
```

When `SEED_DEMO_DATA=true`, the seed also creates verified Manager, Finance,
Operations, and Resident demo accounts. Manager, Finance, and Operations are
assigned to both demo properties; the Resident account is linked to Aanya
Sharma at `OAK TREE HOMES WOMENS PG`.

| Role | Email |
| --- | --- |
| Super Admin | `superadmin@hostel-demo.local` |
| Owner/Admin | `owner@hostel-demo.local` |
| Manager/Warden | `manager@hostel-demo.local` |
| Finance | `finance@hostel-demo.local` |
| Operations | `ops@hostel-demo.local` |
| Resident | `resident@hostel-demo.local` |

Password for all demo accounts: `HostelDemo2026!`

The demo credentials are public and for local development only. Do not use
them outside a disposable development database. The separate regular
super-admin seed is skipped unless `SUPER_ADMIN_PASSWORD` is set.

## Google Sheet intake

The Owner/Admin **Links** section stores a Google Sheet and Google Form URL for
each property. The API polls configured sheets every five minutes. Share each
sheet with the configured Google service-account email as a Viewer; the API
uses the `spreadsheets.readonly` scope and does not access Google Form responses
directly.

Set these variables in the API environment to enable polling:

```dotenv
GOOGLE_SERVICE_ACCOUNT_EMAIL=service-account@example.iam.gserviceaccount.com
GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----\n"
```

Keep the private key in environment/secret storage only. Do not commit it or
place it in the Flutter app. When either variable is unset, polling stays
disabled and the API logs a warning.

The first sheet row must contain these column names: `Timestamp`, `First name`,
`Last name`, `Phone`, `Email`, `Date of birth`, `Expected move-in date`, and
`Notes`. Timestamp, first name, last name, phone, email, and expected move-in
date are required; date of birth and notes are optional. Rows with missing
required values or invalid email, phone, or dates appear in Intake with
validation errors and cannot be approved until corrected. The importer stores
only these columns; do not add Aadhaar or other government-ID columns. Rows are
deduplicated by a SHA-256 key derived from timestamp and normalized email, never
the row number; incomplete identities also include the expected row values so
distinct invalid submissions are not collapsed. The same key is valid in
different properties.

Owners and assigned managers can review requests from the property-scoped
**Intake** section, select a currently vacant bed, and approve or reject
requests. Approval rechecks bed availability and creates the tenant, allocation,
and intake status in one database transaction. Rejections require a reason.

## UI implementation status

Implemented: login, owner signup and email verification; Owner/Admin dashboard,
properties/buildings/floors/rooms/beds, tenants, allocations and move-out,
invoices/payments/refunds, complaints, visitors, notices, expenses, staff and
role assignment, Empty Beds, reports, and audit log. Manager/Warden includes
assigned-property occupancy and Empty Beds, tenants, allocation transfers,
intake review, operations, and a read-only invoice summary. The Owner/Admin
panel includes per-property Google Sheet/Form links and intake review. Finance
includes invoices, payment recording, refunds, expenses, and collections
reports. Operations staff
includes visitor check-in/check-out, assigned-property complaint triage, and
read-only notices with minimal tenant information. Residents can view their own
profile and current allocation, invoices and receipts, create complaints, and
read property notices. Razorpay checkout is available on Android and iOS; the
API creates orders and only verified webhooks change payment status.

Super Admin includes organizations, plans, subscriptions, usage, and
support-ticket triage. The public area at `/public` lists published properties
and submits enquiries without requiring login.

Not yet built as full pages: leads/bookings and organization-level
support-ticket management.
The authentication flow is:

1. `POST /api/v1/auth/owner-signup` with organization name, owner name, email,
   password (at least 12 characters), and optional phone.
2. Enter the emailed code at `POST /api/v1/auth/verify-email`.
3. `POST /api/v1/auth/login` with email and password. It returns a short-lived
   access token and a rotating refresh token.
4. Send the access token as `Authorization: Bearer <token>` to
   `GET /api/v1/auth/session` or `GET /api/v1/auth/me`. The latter returns the
   active role, effective permission keys, organization, and assigned property
   IDs. Use `POST /api/v1/auth/refresh` to rotate tokens and
   `POST /api/v1/auth/logout` to revoke a refresh token.

Owner signup requires working SMTP settings in `.env`. Email verification is
implemented; phone verification requires an SMS delivery adapter and is not
included in this implementation.
Configure distinct random 32-character-or-longer values for
`JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET`, and `VERIFICATION_TOKEN_SECRET`.

Owner SMTP credentials are encrypted at rest. Configure
`COMMUNICATIONS_ENCRYPTION_KEY` with a 32-byte key encoded as 64 hexadecimal
characters. Generate a development key with:

```sh
node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
```

`COMMUNICATIONS_ENCRYPTION_KEY_VERSION` defaults to `1`. Keep
`COMMUNICATIONS_ALLOW_PRIVATE_SMTP=false` in production. Set it to `true` only
for a local mail catcher or other explicitly trusted private SMTP host.

The tenant context is resolved from the bearer access token's active
membership. Tenant-scoped Prisma access is available through
`TenantPrismaService`; use the regular `PrismaService` only for global identity
and session resolution.

## Authorization

Use `@RequirePermission('permission.key')` on protected handlers. It applies
session authentication and checks the permission against the active role. For
property-scoped handlers, set `propertyIdSource` so the policy can enforce the
membership's assignments. Record-specific denials return 404. Any
`recordState` used for resident ownership or minimal ops access must be loaded
server-side, never copied from request input.

Refunds, role grants, allocation transfers, and move-out settlements are
sensitive by default. Require a non-empty `reason` and target ID. The audit
interceptor records decorated sensitive actions after successful handlers;
allocation transfers and move-outs record their audit event inside the same
database transaction as the allocation change.

## Property Inventory

Inventory routes manage properties and their nested buildings, floors, rooms,
and beds under `/api/v1`. Reads are paginated (`page`, `limit`; maximum limit
100). Mutations require the appropriate `property.manage` or `inventory.manage`
permission and are limited to properties assigned to the caller's membership.
Room amenities are stored on rooms; bed rent and deposits are stored as integer
paise values (`monthlyRentPaise`, `depositAmountPaise`). Deletes deactivate
records rather than removing historical inventory.

Use `GET /api/v1/beds/available?propertyId=<id>&page=1&limit=20` to list active
beds in a property without a currently active allocation.
`GET /api/v1/properties/:propertyId/empty-beds` returns floor and room vacancy
counts with the vacant beds nested below each room. It requires `property.read`
and restricts managers to their assigned properties; allocating a bed still
requires `allocation.create` through the allocation API.

## Staff Management

Staff listing requires `staff.manage`; invites and membership changes require
both `staff.manage` and `role.grant`. `POST /api/v1/staff/invitations` accepts
an email, name, role ID, property IDs, and a reason. It emails a one-time
invitation token that expires after 24 hours. A new user accepts it at
`POST /api/v1/staff/accept-invitation` and sets a password; an existing verified
user accepts without changing their password. The token is stored in Redis and
consumed once.

Use `GET /api/v1/staff?page=1&limit=20` (or add `propertyId` for property-scoped
staff access), `PATCH /api/v1/staff/:membershipId` to change the role and/or
property assignments, and `DELETE /api/v1/staff/:membershipId` to deactivate a
membership. Role or membership changes require a reason and create audit
events.

## Tenants and Allocations

Create a tenant with `POST /api/v1/tenants`, including the property ID and
basic profile fields. The organization is always taken from the authenticated
session. Use `GET /api/v1/tenants?page=1&limit=20` (add `propertyId` for a
property-scoped role), `GET /api/v1/tenants/:tenantId`, and
`PATCH /api/v1/tenants/:tenantId` for profile management.

To create resident access, send `POST /api/v1/tenants/:tenantId/resident-invitation`
with a `reason`. The resident receives a one-time email token and sets their
own password at `POST /api/v1/resident-invitations/accept` with the token and
password. Acceptance creates the resident login, membership, property
assignment, and tenant link transactionally.

Create an allocation with `POST /api/v1/allocations` using `tenantId` and
`bedId`. Transfer with `POST /api/v1/allocations/:allocationId/transfer` using
the destination `bedId` and a reason. Move out with `POST /api/v1/move-outs`
using `tenantId` and a reason. Transfers and move-outs preserve allocation
history, update the active tenant/property state transactionally, and write an
audit event. PostgreSQL's allocation exclusion constraint is the final guard
against concurrent overlapping bed allocations; conflicts return
`ALLOCATION_CONFLICT`.

## Billing and Payments

Money fields in the API use integer paise. Creating an allocation snapshots the
bed rent and deposit, issues the first rent invoice immediately, and creates a
deposit invoice. Transfers preserve the deposit held and invoice only a positive
deposit difference. The daily BullMQ worker catches up rent invoices using the
check-in-day monthly anchor and prorates final partial periods.

`POST /api/v1/payments/create` accepts an `invoiceId`, an `idempotencyKey`, and
an optional `amountPaise`. Partial payments are disabled by default; an owner
can configure the organization through `PATCH /api/v1/billing/settings`.
Open orders count against the invoice balance and expire after 30 minutes.
Razorpay credentials must be configured from the Razorpay **Test Mode** in
`.env` (`RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, and
`RAZORPAY_WEBHOOK_SECRET`). Configure the Razorpay webhook URL as
`/api/v1/payments/webhook` and subscribe to payment capture/failure and refund
processed/failure events. Captures are recorded only after signature,
order, amount, and currency reconciliation. `POST /api/v1/refunds` computes
the refundable balance on the server; clients do not submit a refund amount.
Razorpay webhook payloads are signature-verified in full, while only the
payment/refund identifiers, amount, currency, and status are retained.

Payment and refund ledger rows, provider events, attempts, and receipts are
append-only at the database layer. Receipt numbers are sequential per
organization. Staff can record verified cash/bank payments with a reference;
refunds require `payment.refund` and a reason. Cash/bank refunds are completed
only after a reference is recorded.
Residents can read their own profile and server-selected current allocation
from `GET /api/v1/tenants/me`, and their own receipts from
`GET /api/v1/receipts`. The resident app creates a payment order through the
API; it never records a payment as paid from checkout callbacks.

Move-out creates a draft deposit settlement, automatically includes unpaid
invoice balances as deductions, and keeps the allocation settlement-pending
until approved refunds and any shortfall invoice are resolved. Draft deductions
can be added or cancelled and recreated; approval requires `payment.refund`, a
reason, and an audit event. A provider refund failure or an ambiguous provider
response leaves the settlement unresolved for reconciliation; failed refunds
are not counted as completed payouts.

The application starts a BullMQ worker using `REDIS_URL`. The recurring rent
catch-up job runs daily at 02:00 according to the worker host's timezone.

## Operations

Property-scoped operations routes derive the organization from the authenticated
session and check the member's property assignments:

- Complaints: `GET/POST /api/v1/properties/:propertyId/complaints` and
  `PATCH /api/v1/properties/:propertyId/complaints/:complaintId`. Residents can
  create complaints and only read their own; complaint staff can manage the
  property's queue.
- Visitors: `GET/POST /api/v1/properties/:propertyId/visitors`; use
  `POST /:visitorId/check-in`, `/check-out`, or `/cancel` under that route,
  each with a reason that is recorded in the audit log.
- Notices: `GET/POST /api/v1/properties/:propertyId/notices` and
  `PATCH /api/v1/properties/:propertyId/notices/:noticeId`. Property managers
  can publish/unpublish notices and set an expiry.
- Leads and bookings: list/create/update under
  `/api/v1/properties/:propertyId/leads` and `/bookings`.
- Expenses: list/create under
  `/api/v1/properties/:propertyId/expenses`; transition an expense with
  `PATCH /:expenseId/status` and a reason. Amounts are integer paise; financial
  entries cannot be deleted or have their amount overwritten.

Properties are private by default. An owner/admin can publish one by setting
`isPublished: true` through `PATCH /api/v1/properties/:propertyId`. The public
`GET /api/v1/public/properties` endpoint returns only the published property's
ID, name, and address. `POST /api/v1/public/enquiry` accepts a property ID, name,
message, and at least one of email or phone; it creates a lead in the
organization belonging to that published property. Enquiries are limited to
10 requests per IP per minute using Redis.

## Reports and Super Admin

- `GET /api/v1/reports/occupancy` reports active beds, occupied/vacant counts,
  and occupancy percentage by property. Managers see assigned properties;
  owners see active properties in their organization. An optional
  `propertyId` narrows the result.
- `GET /api/v1/reports/collections` reports net payment collections (payments
  less refunds) and outstanding pending/overdue invoice balances per property.
  Monetary values are strings in paise; pending and overdue are current
  outstanding balances, while paid is all-time net collections. Managers and
  finance staff are limited to assigned properties.

All `/api/v1/super-admin/*` routes require an active user with
`isSuperAdmin=true`, independently checked by a dedicated guard and the
service. They provide paginated organization and plan listings, organization
status management, plan creation/update/deactivation, subscription
listing/assignment/cancellation, and per-organization usage counts. Organization
status changes, subscription assignment, and cancellation require a reason and
write an audit event. Plans are deactivated rather than deleted.

## Audit Events and Support Tickets

`GET /api/v1/audit-events` requires `audit.read` and supports pagination plus
`from`, `to`, `actorUserId`, `action`, `entityType`, and `propertyId` filters.
Owners can read their organization's audit events; other permitted roles are
restricted to assigned properties. Sensitive values in event metadata,
including old/new values, are masked in responses.

Organization owners can create and list tickets at
`/api/v1/support-tickets` and reply at
`/api/v1/support-tickets/:ticketId/messages`. The organization is derived from
the authenticated session. Super admins can list tickets across organizations
at `/api/v1/super-admin/support-tickets`, reply to a ticket, and change its
status with `PATCH /api/v1/super-admin/support-tickets/:ticketId/status`.
Status changes require a reason and create an audit event.

## Common Commands

```sh
npm run build
npm run test
npm run test:integration --workspace=apps/api
npm run prisma:migrate --workspace=apps/api
npm run prisma:migrate:deploy --workspace=apps/api
npm run prisma:seed --workspace=apps/api
docker compose down
docker compose down -v
```

The final command removes PostgreSQL and Redis data volumes.

The PostgreSQL integration tests cover tenant isolation, allocation
concurrency/exclusion, append-only financial and provider-event records,
webhook uniqueness, audit-event scope, and support-ticket scope. They require a
dedicated database with `test` in its name and all Prisma migrations applied.
For a fresh Docker Compose test database, create one with:

```sh
docker compose exec -T postgres createdb -U hostel hostel_test
```

Then in PowerShell, set the test URL, apply migrations, and run the live tests:

```powershell
$env:TEST_DATABASE_URL = "postgresql://hostel:change-me@localhost:5433/hostel_test"
$env:DATABASE_URL = $env:TEST_DATABASE_URL
npm run prisma:migrate:deploy --workspace=apps/api
npm run prisma:seed --workspace=apps/api
npm run test:integration --workspace=apps/api
```

The super-admin account is optional. The tests use unique fixture IDs and
remove their mutable rows; append-only database checks run inside rolled-back
transactions.
