CREATE TYPE "SupportTicketStatus" AS ENUM (
    'OPEN',
    'IN_PROGRESS',
    'RESOLVED',
    'CLOSED'
);

CREATE TYPE "SupportTicketPriority" AS ENUM (
    'LOW',
    'NORMAL',
    'HIGH',
    'URGENT'
);

ALTER TABLE "Property"
    ADD CONSTRAINT "Property_id_organizationId_key"
        UNIQUE ("id", "organizationId");

ALTER TABLE "AuditEvent"
    ADD COLUMN "propertyId" TEXT;

CREATE INDEX "AuditEvent_organizationId_propertyId_createdAt_idx"
    ON "AuditEvent"("organizationId", "propertyId", "createdAt");

CREATE TABLE "SupportTicket" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "createdBy" TEXT NOT NULL,
    "subject" TEXT NOT NULL,
    "status" "SupportTicketStatus" NOT NULL DEFAULT 'OPEN',
    "priority" "SupportTicketPriority" NOT NULL DEFAULT 'NORMAL',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "SupportTicket_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "SupportTicketMessage" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "ticketId" TEXT NOT NULL,
    "createdBy" TEXT NOT NULL,
    "body" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "SupportTicketMessage_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "SupportTicket_id_organizationId_key"
    ON "SupportTicket"("id", "organizationId");

CREATE INDEX "SupportTicket_organizationId_status_createdAt_idx"
    ON "SupportTicket"("organizationId", "status", "createdAt");

CREATE INDEX "SupportTicketMessage_organizationId_ticketId_createdAt_idx"
    ON "SupportTicketMessage"("organizationId", "ticketId", "createdAt");

UPDATE "AuditEvent" AS event
SET "propertyId" = property."id"
FROM "Property" AS property
WHERE event."propertyId" IS NULL
  AND event."metadata"->>'propertyId' = property."id"
  AND event."organizationId" = property."organizationId";

ALTER TABLE "AuditEvent"
    ADD CONSTRAINT "AuditEvent_propertyId_organizationId_fkey"
        FOREIGN KEY ("propertyId", "organizationId")
        REFERENCES "Property"("id", "organizationId")
        ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "SupportTicket"
    ADD CONSTRAINT "SupportTicket_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "SupportTicket_createdBy_fkey"
        FOREIGN KEY ("createdBy") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "SupportTicketMessage"
    ADD CONSTRAINT "SupportTicketMessage_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "SupportTicketMessage_ticketId_organizationId_fkey"
        FOREIGN KEY ("ticketId", "organizationId")
        REFERENCES "SupportTicket"("id", "organizationId")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "SupportTicketMessage_createdBy_fkey"
        FOREIGN KEY ("createdBy") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
