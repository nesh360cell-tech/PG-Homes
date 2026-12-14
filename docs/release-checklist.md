# Release verification checklist

The API unit suite and PostgreSQL integration suite are both run by
`.github/workflows/ci.yml`. Run the same checks locally from the repository
root:

```sh
npm ci
npm run prisma:generate --workspace=apps/api
npm run prisma:migrate:deploy --workspace=apps/api
npm run lint --workspace=apps/api
npm test --workspace=apps/api -- --runInBand
npm run test:integration --workspace=apps/api
npm run build --workspace=apps/api
```

Set `TEST_DATABASE_URL` to a dedicated PostgreSQL database whose name contains
`test` before running the integration suite. Do not point it at development or
production data.

The API unit suite and all five PostgreSQL integration suites passed locally
for this checklist. Each critical invariant below has passing test evidence.

| Blueprint invariant | Test evidence |
| --- | --- |
| Organization scope comes from the authenticated session; cross-organization records are not visible | `TenantPrismaService constrains reads to the authenticated organization even when another org ID is requested`; PostgreSQL `does not return another organization tenant, even when its ID and org ID are requested` |
| Inaccessible records return 404, and assigned-property access is enforced | `PermissionGuard returns 404 for a denied permission on an identified record`; `PolicyService restricts property-scoped permissions to assigned properties`; `AllocationService hides a bed outside the actor property scope` |
| Client-supplied roles, financial amounts, and payment states are not authoritative | `AuthService returns the active role, effective grants, and property scope`; `BillingService computes a full order amount from the invoice balance on the server`; `BillingService rejects an invalid webhook signature before writing payment state`; `RazorpayAdapter verifies the signature against the exact raw webhook bytes` |
| One bed cannot have overlapping active allocations | PostgreSQL `rejects overlapping active allocations through the PostgreSQL exclusion constraint`; concurrency `allows only one concurrent request to allocate the same bed` |
| Payment, ledger, receipt, and provider-event history is append-only; refund references an existing payment | PostgreSQL integration tests reject `UPDATE` and `DELETE` on `Payment`, `LedgerEntry`, `Receipt`, and `ProviderEvent`; `rejects refunds without an original payment`; `rejects duplicate webhook event IDs and Razorpay payment IDs` |
| Allocation history is preserved and rent periods do not drift or lose partial periods | `AllocationService ends allocation history and audits the move-out in the same transaction`; rent-period tests `clamps a month-end check-in without drifting the anchor day` and `prorates the final partial period in integer paise` |
| Google Sheet intake rows are idempotent and property-scoped; approval rechecks bed vacancy | Intake unit tests cover duplicate-row deduplication, identical keys in different properties, invalid-row retention, unassigned-manager denial, and failed approval when allocation reports the bed occupied |
| Sensitive actions require a reason and create an audit event | `PermissionGuard requires a reason before allowing a sensitive action`; `AuditInterceptor writes actor, reason, action, and target after a sensitive handler succeeds` |

CI also runs Flutter analysis and tests, then builds the Android debug APK and
Windows debug application.

## Known release blocker

`npm audit --omit=dev` currently reports five high-severity findings in the
production dependency graph, including Nodemailer and Prisma transitive
dependencies. The audit suggests major-version upgrades for the affected
packages; those upgrades were not made as part of this tooling change. Review
and resolve these findings before treating a production release as approved.
