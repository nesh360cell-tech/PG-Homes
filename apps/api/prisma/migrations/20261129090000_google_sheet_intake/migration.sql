CREATE TYPE "IntakeRequestStatus" AS ENUM (
    'PENDING',
    'APPROVED',
    'REJECTED'
);

ALTER TABLE "Property"
    ADD COLUMN "googleSheetUrl" TEXT,
    ADD COLUMN "googleFormUrl" TEXT;

CREATE TABLE "IntakeRequest" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "propertyId" TEXT NOT NULL,
    "sheetRowKey" TEXT NOT NULL,
    "rawData" JSONB NOT NULL,
    "validationErrors" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    "status" "IntakeRequestStatus" NOT NULL DEFAULT 'PENDING',
    "rejectionReason" TEXT,
    "reviewedBy" TEXT,
    "reviewedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "IntakeRequest_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "IntakeRequest_organizationId_propertyId_sheetRowKey_key"
    ON "IntakeRequest"("organizationId", "propertyId", "sheetRowKey");

CREATE INDEX "IntakeRequest_organizationId_propertyId_status_createdAt_idx"
    ON "IntakeRequest"("organizationId", "propertyId", "status", "createdAt");

ALTER TABLE "IntakeRequest"
    ADD CONSTRAINT "IntakeRequest_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "IntakeRequest_propertyId_organizationId_fkey"
        FOREIGN KEY ("propertyId", "organizationId")
        REFERENCES "Property"("id", "organizationId")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "IntakeRequest_reviewedBy_fkey"
        FOREIGN KEY ("reviewedBy") REFERENCES "User"("id")
        ON DELETE SET NULL ON UPDATE CASCADE;

INSERT INTO "Permission" ("id", "key", "description")
VALUES
    ('permission_intake_read', 'intake.read', 'Permission: intake.read'),
    ('permission_intake_review', 'intake.review', 'Permission: intake.review')
ON CONFLICT ("key") DO NOTHING;

INSERT INTO "RolePermission" ("organizationId", "roleId", "permissionId")
SELECT NULL, role."id", permission."id"
FROM "Role" AS role
CROSS JOIN "Permission" AS permission
WHERE role."organizationId" IS NULL
  AND role."key" IN ('owner_admin', 'manager')
  AND permission."key" IN ('intake.read', 'intake.review')
ON CONFLICT ("roleId", "permissionId") DO NOTHING;
