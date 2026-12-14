ALTER TABLE "Property"
    ADD COLUMN "notificationEmail" TEXT;

ALTER TABLE "Tenant"
    ADD COLUMN "governmentIdDocumentUrl" TEXT;

ALTER TABLE "IntakeRequest"
    ADD COLUMN "expectedMoveOutDate" TIMESTAMP(3),
    ADD COLUMN "governmentIdDocumentUrl" TEXT;

ALTER TABLE "Allocation"
    ADD COLUMN "expectedMoveOutDate" TIMESTAMP(3),
    ADD COLUMN "moveOutReminderSentAt" TIMESTAMP(3);
