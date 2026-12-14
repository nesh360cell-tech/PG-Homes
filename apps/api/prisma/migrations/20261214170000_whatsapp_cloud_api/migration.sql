CREATE TYPE "WhatsAppTemplateType" AS ENUM (
    'TENANT_WELCOME',
    'RENT_REMINDER'
);

CREATE TYPE "WhatsAppTemplateStatus" AS ENUM (
    'DRAFT',
    'PENDING',
    'APPROVED',
    'REJECTED',
    'PAUSED',
    'DISABLED'
);

CREATE TABLE "WhatsAppTemplate" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "type" "WhatsAppTemplateType" NOT NULL,
    "name" TEXT NOT NULL,
    "language" TEXT NOT NULL,
    "category" TEXT NOT NULL,
    "status" "WhatsAppTemplateStatus" NOT NULL DEFAULT 'DRAFT',
    "metaTemplateId" TEXT,
    "rejectionReason" TEXT,
    "lastSyncedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "WhatsAppTemplate_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "WhatsAppTemplate_organizationId_type_key"
    ON "WhatsAppTemplate"("organizationId", "type");
CREATE UNIQUE INDEX "WhatsAppTemplate_organizationId_name_language_key"
    ON "WhatsAppTemplate"("organizationId", "name", "language");
CREATE INDEX "WhatsAppTemplate_organizationId_status_idx"
    ON "WhatsAppTemplate"("organizationId", "status");

ALTER TABLE "WhatsAppTemplate"
    ADD CONSTRAINT "WhatsAppTemplate_organizationId_fkey"
    FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE;
