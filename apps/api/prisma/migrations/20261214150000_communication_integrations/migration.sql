CREATE TYPE "NotificationChannel" AS ENUM ('EMAIL', 'WHATSAPP');

CREATE TYPE "IntegrationStatus" AS ENUM (
    'NOT_CONFIGURED',
    'PENDING_VERIFICATION',
    'CONNECTED',
    'ERROR',
    'DISCONNECTED'
);

CREATE TABLE "OrganizationIntegration" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "channel" "NotificationChannel" NOT NULL,
    "status" "IntegrationStatus" NOT NULL DEFAULT 'NOT_CONFIGURED',
    "displayName" TEXT,
    "fromAddress" TEXT,
    "config" JSONB,
    "secretsEncrypted" TEXT,
    "secretsKeyVersion" INTEGER,
    "lastVerifiedAt" TIMESTAMP(3),
    "lastTestAt" TIMESTAMP(3),
    "lastError" TEXT,
    "connectedByUserId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "OrganizationIntegration_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "OrganizationIntegration_organizationId_channel_key"
    ON "OrganizationIntegration"("organizationId", "channel");

CREATE INDEX "OrganizationIntegration_organizationId_idx"
    ON "OrganizationIntegration"("organizationId");

ALTER TABLE "OrganizationIntegration"
    ADD CONSTRAINT "OrganizationIntegration_organizationId_fkey"
    FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE;

-- Align existing property relations with the current Prisma schema.
ALTER TABLE "Booking"
    DROP CONSTRAINT "Booking_propertyId_fkey";
ALTER TABLE "Complaint"
    DROP CONSTRAINT "Complaint_propertyId_fkey";
ALTER TABLE "Lead"
    DROP CONSTRAINT "Lead_propertyId_fkey";
ALTER TABLE "Visitor"
    DROP CONSTRAINT "Visitor_propertyId_fkey";

DROP INDEX "Complaint_organizationId_idx";
DROP INDEX "Complaint_organizationId_status_idx";
CREATE INDEX "Complaint_organizationId_status_createdAt_idx"
    ON "Complaint"("organizationId", "status", "createdAt");

ALTER TABLE "Lead"
    ADD CONSTRAINT "Lead_propertyId_organizationId_fkey"
    FOREIGN KEY ("propertyId", "organizationId")
    REFERENCES "Property"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Booking"
    ADD CONSTRAINT "Booking_propertyId_organizationId_fkey"
    FOREIGN KEY ("propertyId", "organizationId")
    REFERENCES "Property"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Complaint"
    ADD CONSTRAINT "Complaint_propertyId_organizationId_fkey"
    FOREIGN KEY ("propertyId", "organizationId")
    REFERENCES "Property"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Visitor"
    ADD CONSTRAINT "Visitor_propertyId_organizationId_fkey"
    FOREIGN KEY ("propertyId", "organizationId")
    REFERENCES "Property"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
