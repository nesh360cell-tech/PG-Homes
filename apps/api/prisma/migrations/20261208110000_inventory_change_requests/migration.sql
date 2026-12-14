CREATE TYPE "ChangeRequestEntityType" AS ENUM ('PROPERTY', 'BUILDING', 'FLOOR', 'ROOM', 'BED');
CREATE TYPE "ChangeRequestAction" AS ENUM ('DELETE', 'MODIFY');
CREATE TYPE "ChangeRequestStatus" AS ENUM ('PENDING', 'APPROVED', 'REJECTED');

CREATE TABLE "ChangeRequest" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "propertyId" TEXT,
    "entityType" "ChangeRequestEntityType" NOT NULL,
    "entityId" TEXT NOT NULL,
    "action" "ChangeRequestAction" NOT NULL,
    "proposedValues" JSONB,
    "reason" TEXT NOT NULL,
    "requestedBy" TEXT NOT NULL,
    "status" "ChangeRequestStatus" NOT NULL DEFAULT 'PENDING',
    "reviewedBy" TEXT,
    "reviewedAt" TIMESTAMP(3),
    "rejectionReason" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "ChangeRequest_pkey" PRIMARY KEY ("id")
);

CREATE INDEX "ChangeRequest_organizationId_status_createdAt_idx" ON "ChangeRequest"("organizationId", "status", "createdAt");
CREATE INDEX "ChangeRequest_organizationId_propertyId_status_idx" ON "ChangeRequest"("organizationId", "propertyId", "status");
CREATE INDEX "ChangeRequest_organizationId_entityType_entityId_idx" ON "ChangeRequest"("organizationId", "entityType", "entityId");

ALTER TABLE "ChangeRequest" ADD CONSTRAINT "ChangeRequest_organizationId_fkey"
    FOREIGN KEY ("organizationId") REFERENCES "Organization"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "ChangeRequest" ADD CONSTRAINT "ChangeRequest_propertyId_fkey"
    FOREIGN KEY ("propertyId") REFERENCES "Property"("id") ON DELETE SET NULL ON UPDATE CASCADE;
ALTER TABLE "ChangeRequest" ADD CONSTRAINT "ChangeRequest_requestedBy_fkey"
    FOREIGN KEY ("requestedBy") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "ChangeRequest" ADD CONSTRAINT "ChangeRequest_reviewedBy_fkey"
    FOREIGN KEY ("reviewedBy") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

INSERT INTO "Permission" ("id", "key", "description", "createdAt")
VALUES
    ('inventory-request-permission', 'inventory.request', 'Request inventory changes', CURRENT_TIMESTAMP),
    ('inventory-request-review-permission', 'inventory.request.review', 'Review inventory change requests', CURRENT_TIMESTAMP)
ON CONFLICT ("key") DO NOTHING;

INSERT INTO "RolePermission" ("organizationId", "roleId", "permissionId")
SELECT NULL, role."id", permission."id"
FROM "Role" role
JOIN "Permission" permission
  ON (role."key" = 'manager' AND permission."key" = 'inventory.request')
  OR (role."key" = 'owner_admin' AND permission."key" IN ('inventory.request', 'inventory.request.review'))
WHERE role."organizationId" IS NULL
ON CONFLICT ("roleId", "permissionId") DO NOTHING;
