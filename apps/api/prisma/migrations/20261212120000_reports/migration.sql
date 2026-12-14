CREATE TYPE "ReportRunType" AS ENUM (
    'OCCUPANCY',
    'FINANCIAL',
    'TENANTS',
    'PROPERTY_PERFORMANCE',
    'CUSTOM'
);

CREATE TABLE "ReportRun" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "type" "ReportRunType" NOT NULL,
    "propertyId" TEXT,
    "periodStart" TIMESTAMP(3) NOT NULL,
    "periodEnd" TIMESTAMP(3) NOT NULL,
    "parameters" JSONB NOT NULL,
    "generatedById" TEXT NOT NULL,
    "generatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ReportRun_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "ReportRun_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT "ReportRun_propertyId_organizationId_fkey"
        FOREIGN KEY ("propertyId", "organizationId")
        REFERENCES "Property"("id", "organizationId")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT "ReportRun_generatedById_fkey"
        FOREIGN KEY ("generatedById") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE
);

CREATE INDEX "ReportRun_organizationId_generatedAt_idx"
    ON "ReportRun"("organizationId", "generatedAt");
CREATE INDEX "ReportRun_organizationId_propertyId_generatedAt_idx"
    ON "ReportRun"("organizationId", "propertyId", "generatedAt");
