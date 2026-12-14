CREATE TYPE "NotificationType" AS ENUM (
    'TENANT_WELCOME',
    'RENT_INVOICE',
    'RENT_REMINDER',
    'TEST'
);

CREATE TYPE "NotificationStatus" AS ENUM (
    'QUEUED',
    'SENDING',
    'SENT',
    'DELIVERED',
    'READ',
    'FAILED',
    'SKIPPED',
    'CANCELLED'
);

ALTER TABLE "Tenant"
    ADD COLUMN "whatsappConsentAt" TIMESTAMP(3),
    ADD COLUMN "whatsappConsentSource" TEXT,
    ADD COLUMN "whatsappOptedOutAt" TIMESTAMP(3),
    ADD COLUMN "emailOptedOutAt" TIMESTAMP(3);

CREATE TABLE "NotificationLog" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "propertyId" TEXT,
    "tenantId" TEXT,
    "invoiceId" TEXT,
    "allocationId" TEXT,
    "channel" "NotificationChannel" NOT NULL,
    "type" "NotificationType" NOT NULL,
    "status" "NotificationStatus" NOT NULL DEFAULT 'QUEUED',
    "recipient" TEXT NOT NULL,
    "templateName" TEXT,
    "params" JSONB,
    "idempotencyKey" TEXT NOT NULL,
    "providerMessageId" TEXT,
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "failureCode" TEXT,
    "failureReason" TEXT,
    "skipReason" TEXT,
    "queuedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastAttemptAt" TIMESTAMP(3),
    "sentAt" TIMESTAMP(3),
    "deliveredAt" TIMESTAMP(3),
    "readAt" TIMESTAMP(3),
    "retriedByUserId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "NotificationLog_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "NotificationSetting" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "propertyId" TEXT,
    "emailWelcomeEnabled" BOOLEAN NOT NULL DEFAULT false,
    "emailRentInvoiceEnabled" BOOLEAN NOT NULL DEFAULT false,
    "emailRentReminderEnabled" BOOLEAN NOT NULL DEFAULT false,
    "whatsappWelcomeEnabled" BOOLEAN NOT NULL DEFAULT false,
    "whatsappRentReminderEnabled" BOOLEAN NOT NULL DEFAULT false,
    "reminderOffsetsDays" INTEGER[] NOT NULL DEFAULT ARRAY[3],
    "sendHour" INTEGER NOT NULL DEFAULT 10,
    "timezone" TEXT NOT NULL DEFAULT 'Asia/Kolkata',
    "paymentInstructions" TEXT,

    CONSTRAINT "NotificationSetting_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "NotificationLog_organizationId_idempotencyKey_key"
    ON "NotificationLog"("organizationId", "idempotencyKey");
CREATE INDEX "NotificationLog_organizationId_status_createdAt_idx"
    ON "NotificationLog"("organizationId", "status", "createdAt");
CREATE INDEX "NotificationLog_organizationId_propertyId_createdAt_idx"
    ON "NotificationLog"("organizationId", "propertyId", "createdAt");
CREATE INDEX "NotificationLog_organizationId_tenantId_createdAt_idx"
    ON "NotificationLog"("organizationId", "tenantId", "createdAt");
CREATE INDEX "NotificationLog_organizationId_invoiceId_idx"
    ON "NotificationLog"("organizationId", "invoiceId");
CREATE INDEX "NotificationLog_providerMessageId_idx"
    ON "NotificationLog"("providerMessageId");

CREATE UNIQUE INDEX "NotificationSetting_organizationId_propertyId_key"
    ON "NotificationSetting"("organizationId", "propertyId");
CREATE UNIQUE INDEX "NotificationSetting_organizationId_default_key"
    ON "NotificationSetting"("organizationId")
    WHERE "propertyId" IS NULL;

ALTER TABLE "NotificationLog"
    ADD CONSTRAINT "NotificationLog_organizationId_fkey"
    FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "NotificationLog_propertyId_organizationId_fkey"
    FOREIGN KEY ("propertyId", "organizationId")
    REFERENCES "Property"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "NotificationLog_tenantId_organizationId_fkey"
    FOREIGN KEY ("tenantId", "organizationId")
    REFERENCES "Tenant"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "NotificationLog_invoiceId_fkey"
    FOREIGN KEY ("invoiceId") REFERENCES "Invoice"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "NotificationLog_allocationId_fkey"
    FOREIGN KEY ("allocationId") REFERENCES "Allocation"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "NotificationLog_retriedByUserId_fkey"
    FOREIGN KEY ("retriedByUserId") REFERENCES "User"("id")
    ON DELETE SET NULL ON UPDATE CASCADE;

ALTER TABLE "NotificationSetting"
    ADD CONSTRAINT "NotificationSetting_organizationId_fkey"
    FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "NotificationSetting_propertyId_organizationId_fkey"
    FOREIGN KEY ("propertyId", "organizationId")
    REFERENCES "Property"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
