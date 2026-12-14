# PG / Hostel SaaS: Blueprint (Flutter edition)

## Stack
- Frontend: Flutter (one app for Windows, macOS, Linux, Android, iOS), in /apps/app
- Backend: NestJS REST /api/v1, in /apps/api
- Data: PostgreSQL + Prisma, Redis (cache, rate limits, queues)
- Payments: Razorpay behind an adapter. Email/SMS via adapters.
- KYC verification: OUT OF SCOPE for now. Skip KYC and Aadhaar entirely.

## Surfaces / Panels
Super Admin, Owner/Admin, Manager/Warden, Finance, Ops staff
(front desk/security/housekeeping), Resident, Public visitor (enquiry/booking).

## Hierarchy
Organization > Property > Building > Floor > Room > Bed.
Organization = tenant. Property = operational scope.

## Core flow
Owner signup > create org > add property/rooms/beds/staff > add tenant >
allocate bed > collect deposit > generate rent invoice > payment >
ledger + receipt > complaints/visitors/notices > move-out > release bed.

## Security rules
- Every query scoped by organizationId from the session, never from the request body.
- Never trust role, price or payment state from the client.
- Flutter hides/disables UI by permission, but the API re-checks everything.
- Inaccessible record IDs return 404, not 403.
- Sensitive actions (refund, role grant, move-out settlement, inventory request approval) need permission + reason + audit event.
- Inventory edits and deletions are submitted as organization/property-scoped change requests; only Owner/Admin can approve them, and application plus audit event is transactional.

## Permissions
organization.read/update, property.manage, inventory.manage, inventory.request,
inventory.request.review, lead.manage,
tenant.read/update, allocation.create/transfer, invoice.manage,
payment.record/refund, complaint.manage, visitor.manage, staff.manage,
role.grant, audit.read, export.create, subscription.manage

## Access by role (summary)
- Super Admin: platform only (orgs, plans, subscriptions, support).
- Owner/Admin: everything in their organization.
- Manager: assigned properties; occupancy, tenants, complaints, visitors; invoice summary only; may request inventory changes.
- Finance: invoices, payments, refunds, expenses in assigned properties.
- Ops staff: task screens only, minimal tenant data.
- Resident: own profile, allocation, bills, receipts, complaints, notices.
- Public: published listings and enquiry only.

## Critical invariants
- Never two active tenants in one bed.
- Never mark a payment paid without verified webhook confirmation.
- Never delete or overwrite financial records (append-only, refunds reference the original).
- Keep allocation and rent history. Audit sensitive changes.
- Never allow cross-organization access.

## Phases
MVP: auth, org/property/room/bed, tenants, allocation, rent/payment, dashboard.
Phase 2: deposits, reminders, complaints, visitors, transfers, move-out.
Phase 3: leads/booking, expenses, attendance, analytics.
Phase 4: multi-property enterprise, subscriptions, AI, accounting.