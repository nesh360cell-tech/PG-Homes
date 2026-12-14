ALTER TABLE "Property"
    ADD COLUMN "intakeLastSyncAt" TIMESTAMP(3),
    ADD COLUMN "intakeLastSyncRowCount" INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN "intakeLastSyncError" TEXT;
