ALTER TABLE "Tenant"
    ADD CONSTRAINT "Tenant_id_organizationId_key"
    UNIQUE ("id", "organizationId");

ALTER TABLE "Lead"
    ADD COLUMN "convertedTenantId" TEXT,
    ADD COLUMN "source" TEXT,
    ADD COLUMN "requirement" TEXT,
    ADD COLUMN "followUpAt" TIMESTAMP(3);

ALTER TABLE "IntakeRequest"
    ADD COLUMN "tenantId" TEXT;

CREATE UNIQUE INDEX "Lead_organizationId_convertedTenantId_key"
    ON "Lead"("organizationId", "convertedTenantId");
CREATE UNIQUE INDEX "IntakeRequest_organizationId_tenantId_key"
    ON "IntakeRequest"("organizationId", "tenantId");
CREATE INDEX "Lead_organizationId_propertyId_source_createdAt_idx"
    ON "Lead"("organizationId", "propertyId", "source", "createdAt");
CREATE INDEX "Lead_organizationId_propertyId_followUpAt_idx"
    ON "Lead"("organizationId", "propertyId", "followUpAt");

ALTER TABLE "Lead"
    ADD CONSTRAINT "Lead_convertedTenantId_organizationId_fkey"
    FOREIGN KEY ("convertedTenantId", "organizationId")
    REFERENCES "Tenant"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "IntakeRequest"
    ADD CONSTRAINT "IntakeRequest_tenantId_organizationId_fkey"
    FOREIGN KEY ("tenantId", "organizationId")
    REFERENCES "Tenant"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;

WITH matches AS (
    SELECT
        request."id" AS request_id,
        tenant."id" AS tenant_id,
        COUNT(*) OVER (PARTITION BY request."id") AS request_matches,
        COUNT(*) OVER (PARTITION BY tenant."id") AS tenant_matches
    FROM "IntakeRequest" request
    JOIN "Tenant" tenant
      ON tenant."organizationId" = request."organizationId"
     AND tenant."propertyId" = request."propertyId"
     AND lower(tenant."email") = lower(request."rawData" ->> 'Email')
     AND tenant."phone" = request."rawData" ->> 'Phone'
    WHERE request."status" = 'APPROVED'
      AND request."tenantId" IS NULL
)
UPDATE "IntakeRequest" request
SET "tenantId" = matches.tenant_id
FROM matches
WHERE request."id" = matches.request_id
  AND matches.request_matches = 1
  AND matches.tenant_matches = 1;

WITH matches AS (
    SELECT
        lead."id" AS lead_id,
        tenant."id" AS tenant_id,
        COUNT(*) OVER (PARTITION BY lead."id") AS lead_matches,
        COUNT(*) OVER (PARTITION BY tenant."id") AS tenant_matches
    FROM "Lead" lead
    JOIN "Tenant" tenant
      ON tenant."organizationId" = lead."organizationId"
     AND tenant."propertyId" = lead."propertyId"
     AND (lead."email" IS NULL OR lower(tenant."email") = lower(lead."email"))
     AND (lead."phone" IS NULL OR tenant."phone" = lead."phone")
    WHERE lead."status" = 'CONVERTED'
      AND lead."convertedTenantId" IS NULL
      AND (lead."email" IS NOT NULL OR lead."phone" IS NOT NULL)
)
UPDATE "Lead" lead
SET "convertedTenantId" = matches.tenant_id
FROM matches
WHERE lead."id" = matches.lead_id
  AND matches.lead_matches = 1
  AND matches.tenant_matches = 1;
