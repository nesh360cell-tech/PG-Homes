ALTER TABLE "RolePermission"
ADD COLUMN "organizationId" TEXT;

UPDATE "RolePermission" AS rp
SET "organizationId" = role."organizationId"
FROM "Role" AS role
WHERE rp."roleId" = role."id";

CREATE INDEX "RolePermission_organizationId_idx"
ON "RolePermission"("organizationId");

ALTER TABLE "RolePermission"
ADD CONSTRAINT "RolePermission_organizationId_fkey"
FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "Role"
ADD CONSTRAINT "Role_id_organizationId_key"
UNIQUE ("id", "organizationId");

ALTER TABLE "RolePermission"
ADD CONSTRAINT "RolePermission_roleId_organizationId_fkey"
FOREIGN KEY ("roleId", "organizationId")
REFERENCES "Role"("id", "organizationId")
ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RolePermission"
DROP CONSTRAINT "RolePermission_roleId_fkey";
