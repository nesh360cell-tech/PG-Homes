ALTER TABLE "Tenant"
ADD COLUMN "propertyId" TEXT,
ADD COLUMN "userId" TEXT;

UPDATE "Tenant" AS tenant
SET "propertyId" = (
    SELECT building."propertyId"
    FROM "Allocation" AS allocation
    JOIN "Bed" AS bed ON bed."id" = allocation."bedId"
    JOIN "Room" AS room ON room."id" = bed."roomId"
    JOIN "Floor" AS floor ON floor."id" = room."floorId"
    JOIN "Building" AS building ON building."id" = floor."buildingId"
    WHERE allocation."tenantId" = tenant."id"
      AND allocation."status" = 'ACTIVE'
      AND allocation."startedAt" <= CURRENT_TIMESTAMP
      AND (
        allocation."endedAt" IS NULL
        OR allocation."endedAt" > CURRENT_TIMESTAMP
      )
    ORDER BY allocation."startedAt" DESC
    LIMIT 1
);

CREATE INDEX "Tenant_propertyId_idx" ON "Tenant"("propertyId");
CREATE UNIQUE INDEX "Tenant_organizationId_userId_key"
ON "Tenant"("organizationId", "userId");

ALTER TABLE "Tenant"
ADD CONSTRAINT "Tenant_propertyId_fkey"
FOREIGN KEY ("propertyId") REFERENCES "Property"("id")
ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "Tenant"
ADD CONSTRAINT "Tenant_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id")
ON DELETE SET NULL ON UPDATE CASCADE;
