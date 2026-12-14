# Copilot Instructions

## Project Structure

- Flutter client: `apps/app`
- NestJS REST API: `apps/api`
- API base path: `/api/v1`
- PostgreSQL persistence with Prisma
- Redis for caching, rate limits, and queues
- Razorpay behind an adapter
- Email and SMS behind adapters

Preserve the existing architecture and follow the hierarchy:
`Organization > Property > Building > Floor > Room > Bed`.

An organization is the tenant. A property is the operational scope.

## Scope and Security

- Derive `organizationId` from the authenticated session for every database
  query. Never accept organization scope from request bodies or query params.
- Never allow cross-organization access.
- Never trust role, price, or payment state sent by a client.
- Use API authorization checks for every action. Flutter permission hiding or
  disabling is only a UX convenience.
- Return 404 for inaccessible record IDs, including records outside the
  current organization. Do not reveal access with 403.
- Sensitive actions require the relevant permission and a reason:
  refunds, role grants, move-out settlements, and other security-sensitive
  changes.
- Create audit events for sensitive actions and preserve actors, reasons,
  affected entities, and timestamps.
- Apply the permissions listed in `docs/blueprint.md`; do not invent broader
  client-controlled access.

## Validation and API Contracts

- Validate every API request with typed NestJS DTOs and class validation.
- Reject unknown or malformed input according to the API's validation policy.
- Never trust a payment state or financial amount supplied by the client.
- Use stable, documented error codes for client-facing and integration errors.
- Keep `POST /api/v1`-style REST routes consistent, paginated, and typed.
- Map adapter failures to stable application errors without exposing secrets,
  stack traces, or internal provider payloads.

## Financial and Allocation Invariants

- Never allow two active tenants in one bed.
- Never mark a payment paid without verified webhook confirmation.
- Never delete or overwrite financial records.
- Keep ledger records append-only. Refunds must reference the original
  payment or transaction.
- Preserve allocation and rent history.
- Reconcile payment adapters and webhooks with idempotency and audit trails.
- Verify every financial mutation server-side and use database transactions
  where consistency requires it.

## Explicitly Out of Scope

- Do not implement KYC verification.
- Do not implement Aadhaar collection or Aadhaar verification.
- Do not add KYC documents or identity-verification flows unless this blueprint
  is explicitly revised.

## Testing and Implementation

- Add or update focused tests for authorization scope, inaccessible IDs,
  validation, sensitive-action auditing, allocation uniqueness, and webhook
  payment confirmation.
- Treat Prisma relations and database constraints as additional enforcement
  for cross-organization isolation and the one-active-tenant-per-bed invariant.
- Use the existing project conventions and package scripts once applications
  exist. Do not add speculative abstractions or features outside the requested
  phase.

## UI rules

The Flutter app (`apps/app`) follows this shared visual system. Keep the
existing API contracts, permissions, validation, audit behavior, and business
logic unchanged when implementing UI work.

### Tokens

- Use a light Material 3 theme with no dark navy surfaces.
- Page background: `#F3F4FD`; sidebar, cards, and top bar: white; headings:
  `#0C0E1E`; body text: `#5B6075`; borders: `#E6E8F2`.
- Primary pink: `#FD417F` for buttons, active pagination, and toggles. Active
  navigation pill: left-to-right gradient `#D946C8` to `#FE5E7E`, white text,
  soft glow.
- Mobile header gradient: 135 degrees from `#FD6B94` to `#B661E8`.
- KPI pastel tints (soft gradient to white, radius 16, large faded corner
  icon): purple `#FAE8FD`, blue `#E2EFFD`, green `#E0FDEE`, orange `#FEF0D7`,
  pink-red `#FFE3EC`. Icon colors: `#8B3DF0`, `#2F80ED`, `#16A34A`,
  `#F59E0B`, `#F43F5E`.
- Table header row: lavender `#F1E1FB`.
- Status chips are pills with bold 12px text: green background `#DDF8E6` and
  text `#15803D` (Paid, Active, Success, Vacant); amber `#FEF0D7` and
  `#B45309` (Pending, Inactive, Reserved); red `#FFE0E6` and `#BE123C`
  (Overdue, Rejected, Failed, Occupied); blue `#DBEAFE` and `#1D4ED8` (Open,
  Modify, Application); delete `#FFE0E0` and `#DC2626`; purple `#F3E8FF` and
  `#7E22CE` (Bed, Level, Enquiry).
- Charts use `fl_chart`: primary purple gradient `#955DFB` to `#B15AFA`,
  secondary pink `#FD6490`. Progress colors: collected `#01CD68`, pending
  `#FEB525`, overdue `#FE5B8C`.
- Bundle and use Plus Jakarta Sans. Cards have radius 18, buttons radius 12,
  and soft shadow `0 6 20 rgba(60,50,120,.08)`. Primary buttons are filled
  pink with bold white text. Secondary buttons are white with a 1px border
  and dark text.

### App shell

- Desktop (1100px and wider): 232px white sidebar with a green leaf-circle
  logo, “Oak Tree Homes”, “PROPERTY MANAGEMENT”, a “WORKSPACE” label, and
  these 14 items in order: Dashboard, Properties & Inventory, Requests, Empty
  Beds, Tenants, Allocations, Invoices & Payments, Operations, Staff & Roles,
  Reports, Audit Log, Links, Intake, Support Tickets. Hide entries the user
  cannot access using `can()`. Show avatar initials, name, role, and logout
  action in the footer. The white top bar has Property scope, a search button,
  a notification bell with a red dot, and an avatar.
- Tablet (700px to 1100px): collapsed icon rail.
- Mobile (under 700px): 135-degree gradient header with logo and bell, white
  rounded content sheet with page title and subtitle, and five bottom
  navigation groups. Home contains Dashboard; Spaces contains Properties,
  Requests, Empty Beds, Allocations; People contains Tenants, Staff, Intake;
  Billing contains Invoices and Reports; More contains Operations, Audit Log,
  Links, Support Tickets. The active item uses the pink gradient pill.
- Property scope is one global Riverpod provider shared by all tabs.

### Shared widgets

Reuse shared widgets rather than styling each screen independently:
`AppShell`, `PageHeader`, `KpiCard`, `StatusChip`, `SegmentedTabs` (pink active
pill with count), `FilterBar`, `LavenderDataTable`, pagination text in the
form “Showing 1-6 of N”, `AvatarInitials` (photo only when a URL exists,
otherwise initials), `ProgressBar`, `DonutChart`, `BarChart`, `LineChart`,
`ConfirmDialog` (optional required-reason field), and Loading, Empty, and Error
states.

### Rules for every tab

- Never hardcode sample data. All numbers and rows come from existing APIs; if
  an API does not provide needed data, report that rather than faking it.
- Keep validation, permissions, and audit events. Do not create duplicate
  APIs or tables. Add a migration only for a field explicitly requested.
- Test responsive layouts at 360px, 768px, and 1280px, update widget tests, and
  list changed files in the implementation summary.
