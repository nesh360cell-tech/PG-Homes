CREATE TYPE "ComplaintPriority" AS ENUM ('LOW', 'MEDIUM', 'HIGH');

ALTER TABLE "Organization"
    ADD COLUMN "nextComplaintTicketNumber" INTEGER NOT NULL DEFAULT 1,
    ADD COLUMN "complaintSlaHours" INTEGER NOT NULL DEFAULT 48;

ALTER TABLE "Complaint"
    ADD COLUMN "ticketNumber" INTEGER,
    ADD COLUMN "category" TEXT,
    ADD COLUMN "priority" "ComplaintPriority" NOT NULL DEFAULT 'MEDIUM',
    ADD COLUMN "assigneeUserId" TEXT,
    ADD COLUMN "resolvedAt" TIMESTAMP(3);

WITH numbered AS (
    SELECT
        "id",
        ROW_NUMBER() OVER (
            PARTITION BY "organizationId"
            ORDER BY "createdAt", "id"
        )::INTEGER AS ticket_number
    FROM "Complaint"
)
UPDATE "Complaint" complaint
SET "ticketNumber" = numbered.ticket_number
FROM numbered
WHERE complaint."id" = numbered."id";

UPDATE "Organization" organization
SET "nextComplaintTicketNumber" = COALESCE(
    (
        SELECT MAX(complaint."ticketNumber") + 1
        FROM "Complaint" complaint
        WHERE complaint."organizationId" = organization."id"
    ),
    1
);

UPDATE "Complaint"
SET "resolvedAt" = "updatedAt"
WHERE "status" IN ('RESOLVED', 'CLOSED');

ALTER TABLE "Complaint"
    ALTER COLUMN "ticketNumber" SET NOT NULL,
    ADD CONSTRAINT "Complaint_id_organizationId_key"
        UNIQUE ("id", "organizationId"),
    ADD CONSTRAINT "Complaint_organizationId_ticketNumber_key"
        UNIQUE ("organizationId", "ticketNumber"),
    ADD CONSTRAINT "Complaint_assigneeUserId_fkey"
        FOREIGN KEY ("assigneeUserId") REFERENCES "User"("id")
        ON DELETE SET NULL ON UPDATE CASCADE;

CREATE INDEX "Complaint_organizationId_propertyId_status_createdAt_idx"
    ON "Complaint"("organizationId", "propertyId", "status", "createdAt");
CREATE INDEX "Complaint_organizationId_assigneeUserId_status_createdAt_idx"
    ON "Complaint"("organizationId", "assigneeUserId", "status", "createdAt");

CREATE TABLE "ComplaintMessage" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "complaintId" TEXT NOT NULL,
    "createdByUserId" TEXT,
    "body" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "ComplaintMessage_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "ComplaintMessage_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT "ComplaintMessage_complaintId_organizationId_fkey"
        FOREIGN KEY ("complaintId", "organizationId")
        REFERENCES "Complaint"("id", "organizationId")
        ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT "ComplaintMessage_createdByUserId_fkey"
        FOREIGN KEY ("createdByUserId") REFERENCES "User"("id")
        ON DELETE SET NULL ON UPDATE CASCADE
);

CREATE INDEX "ComplaintMessage_organizationId_complaintId_createdAt_idx"
    ON "ComplaintMessage"("organizationId", "complaintId", "createdAt");

INSERT INTO "ComplaintMessage" (
    "id",
    "organizationId",
    "complaintId",
    "body",
    "createdAt"
)
SELECT
    'legacy-complaint-message-' || complaint."id",
    complaint."organizationId",
    complaint."id",
    complaint."description",
    complaint."createdAt"
FROM "Complaint" complaint
WHERE complaint."description" <> '';
