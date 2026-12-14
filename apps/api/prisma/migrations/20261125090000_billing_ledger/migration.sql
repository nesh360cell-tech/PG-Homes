CREATE TYPE "InvoiceKind" AS ENUM ('GENERAL', 'RENT', 'DEPOSIT', 'SETTLEMENT');
CREATE TYPE "RefundMethod" AS ENUM ('RAZORPAY', 'CASH', 'BANK');
CREATE TYPE "PaymentOrderStatus" AS ENUM (
    'CREATING',
    'OPEN',
    'PAID',
    'OVERPAID',
    'FAILED',
    'EXPIRED',
    'CANCELLED',
    'RECONCILIATION_REQUIRED'
);
CREATE TYPE "PaymentAttemptStatus" AS ENUM (
    'ORDER_CREATED',
    'ORDER_FAILED',
    'CAPTURED',
    'FAILED',
    'REFUND_PROCESSED',
    'REFUND_FAILED',
    'RECONCILIATION_REQUIRED'
);
CREATE TYPE "LedgerEntryType" AS ENUM ('PAYMENT', 'REFUND', 'REVERSAL', 'ADJUSTMENT');
CREATE TYPE "LedgerDirection" AS ENUM ('IN', 'OUT');
CREATE TYPE "ReceiptDocumentType" AS ENUM ('PAYMENT', 'REFUND', 'ADJUSTMENT');
CREATE TYPE "DepositSettlementStatus" AS ENUM ('DRAFT', 'APPROVED', 'PAID', 'CANCELLED');
CREATE TYPE "SettlementDeductionType" AS ENUM (
    'UNPAID_INVOICE',
    'RENT',
    'DAMAGE',
    'UTILITIES',
    'CLEANING',
    'OTHER'
);
ALTER TYPE "AllocationStatus" ADD VALUE 'SETTLEMENT_PENDING';

ALTER TABLE "Organization"
    ADD COLUMN "allowPartialPayments" BOOLEAN NOT NULL DEFAULT false,
    ADD COLUMN "minPartialAmountPaise" BIGINT NOT NULL DEFAULT 100,
    ADD COLUMN "maxPartialPaymentsPerInvoice" INTEGER,
    ADD COLUMN "rentInvoiceLeadDays" INTEGER NOT NULL DEFAULT 5,
    ADD COLUMN "invoiceGraceDays" INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN "depositSettlementDeadlineDays" INTEGER NOT NULL DEFAULT 7,
    ADD COLUMN "nextReceiptNumber" BIGINT NOT NULL DEFAULT 1;

ALTER TABLE "Bed" RENAME COLUMN "monthlyRent" TO "monthlyRentPaise";
ALTER TABLE "Bed" ALTER COLUMN "monthlyRentPaise" TYPE BIGINT
    USING ROUND("monthlyRentPaise" * 100)::BIGINT;
ALTER TABLE "Bed" ADD COLUMN "depositAmountPaise" BIGINT NOT NULL DEFAULT 0;

ALTER TABLE "Allocation"
    ADD COLUMN "rentAmountPaise" BIGINT NOT NULL DEFAULT 0,
    ADD COLUMN "depositAmountPaise" BIGINT NOT NULL DEFAULT 0;
UPDATE "Allocation" AS allocation
SET "rentAmountPaise" = COALESCE(bed."monthlyRentPaise", 0)
FROM "Bed" AS bed
WHERE bed."id" = allocation."bedId";

ALTER TABLE "Invoice" RENAME COLUMN "subtotal" TO "subtotalPaise";
ALTER TABLE "Invoice" ALTER COLUMN "subtotalPaise" TYPE BIGINT
    USING ROUND("subtotalPaise" * 100)::BIGINT;
ALTER TABLE "Invoice" RENAME COLUMN "tax" TO "taxPaise";
ALTER TABLE "Invoice" ALTER COLUMN "taxPaise" TYPE BIGINT
    USING ROUND("taxPaise" * 100)::BIGINT;
ALTER TABLE "Invoice" RENAME COLUMN "total" TO "totalPaise";
ALTER TABLE "Invoice" ALTER COLUMN "totalPaise" TYPE BIGINT
    USING ROUND("totalPaise" * 100)::BIGINT;
ALTER TABLE "Invoice"
    ADD COLUMN "kind" "InvoiceKind" NOT NULL DEFAULT 'GENERAL',
    ADD COLUMN "voidReason" TEXT,
    ADD COLUMN "depositSettlementId" TEXT;

ALTER TABLE "InvoiceLine" RENAME COLUMN "unitPrice" TO "unitPricePaise";
ALTER TABLE "InvoiceLine" ALTER COLUMN "unitPricePaise" TYPE BIGINT
    USING ROUND("unitPricePaise" * 100)::BIGINT;
ALTER TABLE "InvoiceLine" RENAME COLUMN "amount" TO "amountPaise";
ALTER TABLE "InvoiceLine" ALTER COLUMN "amountPaise" TYPE BIGINT
    USING ROUND("amountPaise" * 100)::BIGINT;
ALTER TABLE "InvoiceLine" ADD COLUMN "allocationId" TEXT;
ALTER TABLE "InvoiceLine" ADD COLUMN "periodStart" TIMESTAMP(3),
    ADD COLUMN "periodEnd" TIMESTAMP(3);

ALTER TABLE "Payment" RENAME COLUMN "amount" TO "amountPaise";
ALTER TABLE "Payment" ALTER COLUMN "amountPaise" TYPE BIGINT
    USING ROUND("amountPaise" * 100)::BIGINT;
ALTER TABLE "Payment" ADD COLUMN "paymentOrderId" TEXT;

ALTER TABLE "Refund" RENAME COLUMN "amount" TO "amountPaise";
ALTER TABLE "Refund" ALTER COLUMN "amountPaise" TYPE BIGINT
    USING ROUND("amountPaise" * 100)::BIGINT;
ALTER TABLE "Refund"
    ADD COLUMN "method" "RefundMethod" NOT NULL DEFAULT 'RAZORPAY',
    ADD COLUMN "referenceNumber" TEXT,
    ADD COLUMN "idempotencyKey" TEXT,
    ADD COLUMN "requestedByUserId" TEXT,
    ADD COLUMN "depositSettlementId" TEXT;
ALTER TABLE "Refund" ALTER COLUMN "reason" SET NOT NULL;

ALTER TABLE "Expense" RENAME COLUMN "amount" TO "amountPaise";
ALTER TABLE "Expense" ALTER COLUMN "amountPaise" TYPE BIGINT
    USING ROUND("amountPaise" * 100)::BIGINT;
ALTER TABLE "Plan" RENAME COLUMN "price" TO "pricePaise";
ALTER TABLE "Plan" ALTER COLUMN "pricePaise" TYPE BIGINT
    USING ROUND("pricePaise" * 100)::BIGINT;

CREATE TABLE "PaymentOrder" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "invoiceId" TEXT NOT NULL,
    "amountPaise" BIGINT NOT NULL,
    "currency" TEXT NOT NULL DEFAULT 'INR',
    "status" "PaymentOrderStatus" NOT NULL DEFAULT 'CREATING',
    "provider" TEXT NOT NULL DEFAULT 'razorpay',
    "razorpayOrderId" TEXT,
    "idempotencyKey" TEXT NOT NULL,
    "expiresAt" TIMESTAMP(3) NOT NULL,
    "createdByUserId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "PaymentOrder_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "PaymentOrder_amountPaise_check" CHECK ("amountPaise" > 0)
);

CREATE TABLE "ProviderEvent" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT,
    "provider" TEXT NOT NULL DEFAULT 'razorpay',
    "eventId" TEXT NOT NULL,
    "eventType" TEXT NOT NULL,
    "razorpayPaymentId" TEXT,
    "rawPayload" JSONB NOT NULL,
    "signatureVerified" BOOLEAN NOT NULL,
    "receivedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "ProviderEvent_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "PaymentAttempt" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "paymentOrderId" TEXT NOT NULL,
    "providerEventId" TEXT,
    "razorpayPaymentId" TEXT,
    "eventType" TEXT NOT NULL,
    "status" "PaymentAttemptStatus" NOT NULL,
    "amountPaise" BIGINT,
    "currency" TEXT,
    "signatureVerified" BOOLEAN NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "PaymentAttempt_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "PaymentAttempt_amountPaise_check"
        CHECK ("amountPaise" IS NULL OR "amountPaise" > 0)
);

CREATE TABLE "LedgerEntry" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "invoiceId" TEXT,
    "paymentId" TEXT,
    "refundId" TEXT,
    "type" "LedgerEntryType" NOT NULL,
    "direction" "LedgerDirection" NOT NULL,
    "amountPaise" BIGINT NOT NULL,
    "razorpayPaymentId" TEXT,
    "reversesEntryId" TEXT,
    "reason" TEXT,
    "createdByUserId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "LedgerEntry_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "LedgerEntry_amountPaise_check" CHECK ("amountPaise" > 0)
);

CREATE TABLE "Receipt" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "ledgerEntryId" TEXT NOT NULL,
    "number" BIGINT NOT NULL,
    "documentType" "ReceiptDocumentType" NOT NULL,
    "issuedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "Receipt_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "DepositSettlement" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "allocationId" TEXT NOT NULL,
    "depositHeldPaise" BIGINT NOT NULL,
    "prepaidRentCreditPaise" BIGINT NOT NULL DEFAULT 0,
    "totalDeductionsPaise" BIGINT NOT NULL,
    "refundPaise" BIGINT NOT NULL,
    "shortfallPaise" BIGINT NOT NULL,
    "status" "DepositSettlementStatus" NOT NULL DEFAULT 'DRAFT',
    "reason" TEXT NOT NULL,
    "createdByUserId" TEXT NOT NULL,
    "approvedByUserId" TEXT,
    "approvedAt" TIMESTAMP(3),
    "deadlineAt" TIMESTAMP(3) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "DepositSettlement_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "DepositSettlement_amounts_check" CHECK (
        "depositHeldPaise" >= 0
        AND "prepaidRentCreditPaise" >= 0
        AND "totalDeductionsPaise" >= 0
        AND "refundPaise" >= 0
        AND "shortfallPaise" >= 0
    )
);

CREATE TABLE "SettlementDeduction" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "settlementId" TEXT NOT NULL,
    "invoiceId" TEXT,
    "type" "SettlementDeductionType" NOT NULL,
    "amountPaise" BIGINT NOT NULL,
    "reason" TEXT NOT NULL,
    "note" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "SettlementDeduction_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "SettlementDeduction_amountPaise_check" CHECK ("amountPaise" > 0)
);

CREATE UNIQUE INDEX "PaymentOrder_razorpayOrderId_key" ON "PaymentOrder"("razorpayOrderId");
CREATE UNIQUE INDEX "PaymentOrder_organizationId_idempotencyKey_key"
    ON "PaymentOrder"("organizationId", "idempotencyKey");
CREATE INDEX "PaymentOrder_organizationId_invoiceId_status_idx"
    ON "PaymentOrder"("organizationId", "invoiceId", "status");
CREATE UNIQUE INDEX "PaymentOrder_one_open_per_invoice_key"
    ON "PaymentOrder"("organizationId", "invoiceId")
    WHERE "status" IN ('CREATING', 'OPEN', 'RECONCILIATION_REQUIRED');
CREATE UNIQUE INDEX "ProviderEvent_eventId_key" ON "ProviderEvent"("eventId");
CREATE INDEX "ProviderEvent_organizationId_receivedAt_idx"
    ON "ProviderEvent"("organizationId", "receivedAt");
CREATE INDEX "ProviderEvent_razorpayPaymentId_idx" ON "ProviderEvent"("razorpayPaymentId");
CREATE UNIQUE INDEX "PaymentAttempt_providerEventId_key" ON "PaymentAttempt"("providerEventId");
CREATE INDEX "PaymentAttempt_organizationId_paymentOrderId_createdAt_idx"
    ON "PaymentAttempt"("organizationId", "paymentOrderId", "createdAt");
CREATE INDEX "PaymentAttempt_razorpayPaymentId_idx" ON "PaymentAttempt"("razorpayPaymentId");
CREATE UNIQUE INDEX "Payment_paymentOrderId_key" ON "Payment"("paymentOrderId");
CREATE UNIQUE INDEX "LedgerEntry_razorpayPaymentId_key" ON "LedgerEntry"("razorpayPaymentId");
CREATE UNIQUE INDEX "LedgerEntry_reversesEntryId_key" ON "LedgerEntry"("reversesEntryId");
CREATE INDEX "LedgerEntry_organizationId_invoiceId_createdAt_idx"
    ON "LedgerEntry"("organizationId", "invoiceId", "createdAt");
CREATE INDEX "LedgerEntry_organizationId_paymentId_createdAt_idx"
    ON "LedgerEntry"("organizationId", "paymentId", "createdAt");
CREATE INDEX "LedgerEntry_refundId_idx" ON "LedgerEntry"("refundId");
CREATE UNIQUE INDEX "Receipt_ledgerEntryId_key" ON "Receipt"("ledgerEntryId");
CREATE UNIQUE INDEX "Receipt_organizationId_number_key" ON "Receipt"("organizationId", "number");
CREATE INDEX "Receipt_organizationId_issuedAt_idx" ON "Receipt"("organizationId", "issuedAt");
CREATE UNIQUE INDEX "DepositSettlement_one_active_per_allocation_key"
    ON "DepositSettlement"("organizationId", "allocationId")
    WHERE "status" <> 'CANCELLED';
CREATE INDEX "DepositSettlement_organizationId_status_deadlineAt_idx"
    ON "DepositSettlement"("organizationId", "status", "deadlineAt");
CREATE INDEX "SettlementDeduction_organizationId_settlementId_idx"
    ON "SettlementDeduction"("organizationId", "settlementId");
CREATE UNIQUE INDEX "Invoice_depositSettlementId_key" ON "Invoice"("depositSettlementId");
CREATE UNIQUE INDEX "Invoice_one_deposit_per_allocation_key"
    ON "Invoice"("organizationId", "allocationId")
    WHERE "kind" = 'DEPOSIT';
CREATE UNIQUE INDEX "InvoiceLine_organizationId_allocationId_periodStart_periodE_key"
    ON "InvoiceLine"("organizationId", "allocationId", "periodStart", "periodEnd");
CREATE UNIQUE INDEX "Refund_organizationId_idempotencyKey_key"
    ON "Refund"("organizationId", "idempotencyKey");
CREATE UNIQUE INDEX "Refund_providerRef_key" ON "Refund"("providerRef");

ALTER TABLE "Invoice"
    ADD CONSTRAINT "Invoice_depositSettlementId_fkey"
        FOREIGN KEY ("depositSettlementId") REFERENCES "DepositSettlement"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "InvoiceLine"
    ADD CONSTRAINT "InvoiceLine_allocationId_fkey"
        FOREIGN KEY ("allocationId") REFERENCES "Allocation"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Payment"
    ADD CONSTRAINT "Payment_paymentOrderId_fkey"
        FOREIGN KEY ("paymentOrderId") REFERENCES "PaymentOrder"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Refund"
    ADD CONSTRAINT "Refund_requestedByUserId_fkey"
        FOREIGN KEY ("requestedByUserId") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "Refund_depositSettlementId_fkey"
        FOREIGN KEY ("depositSettlementId") REFERENCES "DepositSettlement"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "PaymentOrder"
    ADD CONSTRAINT "PaymentOrder_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "PaymentOrder_invoiceId_fkey"
        FOREIGN KEY ("invoiceId") REFERENCES "Invoice"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "PaymentOrder_createdByUserId_fkey"
        FOREIGN KEY ("createdByUserId") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "ProviderEvent"
    ADD CONSTRAINT "ProviderEvent_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "PaymentAttempt"
    ADD CONSTRAINT "PaymentAttempt_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "PaymentAttempt_paymentOrderId_fkey"
        FOREIGN KEY ("paymentOrderId") REFERENCES "PaymentOrder"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "PaymentAttempt_providerEventId_fkey"
        FOREIGN KEY ("providerEventId") REFERENCES "ProviderEvent"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "LedgerEntry"
    ADD CONSTRAINT "LedgerEntry_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "LedgerEntry_invoiceId_fkey"
        FOREIGN KEY ("invoiceId") REFERENCES "Invoice"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "LedgerEntry_paymentId_fkey"
        FOREIGN KEY ("paymentId") REFERENCES "Payment"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "LedgerEntry_refundId_fkey"
        FOREIGN KEY ("refundId") REFERENCES "Refund"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "LedgerEntry_createdByUserId_fkey"
        FOREIGN KEY ("createdByUserId") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "LedgerEntry_reversesEntryId_fkey"
        FOREIGN KEY ("reversesEntryId") REFERENCES "LedgerEntry"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Receipt"
    ADD CONSTRAINT "Receipt_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "Receipt_ledgerEntryId_fkey"
        FOREIGN KEY ("ledgerEntryId") REFERENCES "LedgerEntry"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "DepositSettlement"
    ADD CONSTRAINT "DepositSettlement_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "DepositSettlement_allocationId_fkey"
        FOREIGN KEY ("allocationId") REFERENCES "Allocation"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "DepositSettlement_createdByUserId_fkey"
        FOREIGN KEY ("createdByUserId") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "DepositSettlement_approvedByUserId_fkey"
        FOREIGN KEY ("approvedByUserId") REFERENCES "User"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "SettlementDeduction"
    ADD CONSTRAINT "SettlementDeduction_organizationId_fkey"
        FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "SettlementDeduction_settlementId_fkey"
        FOREIGN KEY ("settlementId") REFERENCES "DepositSettlement"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "SettlementDeduction_invoiceId_fkey"
        FOREIGN KEY ("invoiceId") REFERENCES "Invoice"("id")
        ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE OR REPLACE FUNCTION "reject_append_only_mutation"()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION '% records are append-only', TG_TABLE_NAME
        USING ERRCODE = '55000';
END;
$$;

CREATE TRIGGER "Payment_append_only"
BEFORE UPDATE OR DELETE ON "Payment"
FOR EACH ROW EXECUTE FUNCTION "reject_append_only_mutation"();
CREATE TRIGGER "PaymentAttempt_append_only"
BEFORE UPDATE OR DELETE ON "PaymentAttempt"
FOR EACH ROW EXECUTE FUNCTION "reject_append_only_mutation"();
CREATE TRIGGER "ProviderEvent_append_only"
BEFORE UPDATE OR DELETE ON "ProviderEvent"
FOR EACH ROW EXECUTE FUNCTION "reject_append_only_mutation"();
CREATE TRIGGER "LedgerEntry_append_only"
BEFORE UPDATE OR DELETE ON "LedgerEntry"
FOR EACH ROW EXECUTE FUNCTION "reject_append_only_mutation"();
CREATE TRIGGER "Receipt_append_only"
BEFORE UPDATE OR DELETE ON "Receipt"
FOR EACH ROW EXECUTE FUNCTION "reject_append_only_mutation"();

CREATE OR REPLACE FUNCTION "enforce_refund_limit"()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    original_amount BIGINT;
    refunded_amount BIGINT;
BEGIN
    IF NEW.type <> 'REFUND' THEN
        RETURN NEW;
    END IF;
    IF NEW.paymentId IS NULL OR NEW.direction <> 'OUT' THEN
        RAISE EXCEPTION 'Refund ledger entries require an original payment and OUT direction'
            USING ERRCODE = '23514';
    END IF;

    SELECT "amountPaise" INTO original_amount
    FROM "Payment"
    WHERE "id" = NEW.paymentId
      AND "organizationId" = NEW.organizationId
    FOR UPDATE;

    IF original_amount IS NULL THEN
        RAISE EXCEPTION 'Original payment not found in organization'
            USING ERRCODE = '23503';
    END IF;

    SELECT COALESCE(SUM("amountPaise"), 0) INTO refunded_amount
    FROM "LedgerEntry"
    WHERE "paymentId" = NEW.paymentId
      AND "organizationId" = NEW.organizationId
      AND "type" = 'REFUND'
      AND "direction" = 'OUT';

    IF refunded_amount + NEW.amountPaise > original_amount THEN
        RAISE EXCEPTION 'Refund total exceeds original payment'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

INSERT INTO "LedgerEntry" (
    "id", "organizationId", "invoiceId", "paymentId", "type", "direction",
    "amountPaise", "razorpayPaymentId", "createdAt"
)
SELECT
    'legacy-payment-' || payment."id",
    payment."organizationId",
    payment."invoiceId",
    payment."id",
    'PAYMENT',
    'IN',
    payment."amountPaise",
    CASE
        WHEN payment."provider" = 'razorpay'
         AND LEFT(payment."providerRef", 4) = 'pay_'
            THEN payment."providerRef"
        ELSE NULL
    END,
    COALESCE(payment."paidAt", payment."recordedAt")
FROM "Payment" AS payment
WHERE payment."status" = 'PAID'
  AND payment."webhookVerifiedAt" IS NOT NULL
ON CONFLICT DO NOTHING;

INSERT INTO "LedgerEntry" (
    "id", "organizationId", "paymentId", "refundId", "type", "direction",
    "amountPaise", "reason", "createdAt"
)
SELECT
    'legacy-refund-' || refund."id",
    refund."organizationId",
    refund."paymentId",
    refund."id",
    'REFUND',
    'OUT',
    refund."amountPaise",
    refund."reason",
    COALESCE(refund."processedAt", refund."createdAt")
FROM "Refund" AS refund
WHERE refund."status" = 'COMPLETED'
ON CONFLICT DO NOTHING;

WITH numbered AS (
    SELECT
        entry."id" AS "ledgerEntryId",
        entry."organizationId",
        entry."type",
        ROW_NUMBER() OVER (
            PARTITION BY entry."organizationId"
            ORDER BY entry."createdAt", entry."id"
        ) AS receipt_number
    FROM "LedgerEntry" AS entry
)
INSERT INTO "Receipt" (
    "id", "organizationId", "ledgerEntryId", "number", "documentType", "issuedAt"
)
SELECT
    'legacy-receipt-' || numbered."ledgerEntryId",
    numbered."organizationId",
    numbered."ledgerEntryId",
    numbered.receipt_number,
    CASE
        WHEN numbered."type" = 'REFUND' THEN 'REFUND'::"ReceiptDocumentType"
        WHEN numbered."type" = 'ADJUSTMENT' THEN 'ADJUSTMENT'::"ReceiptDocumentType"
        ELSE 'PAYMENT'::"ReceiptDocumentType"
    END,
    entry."createdAt"
FROM numbered
JOIN "LedgerEntry" AS entry ON entry."id" = numbered."ledgerEntryId";

CREATE TRIGGER "LedgerEntry_refund_limit"
BEFORE INSERT ON "LedgerEntry"
FOR EACH ROW EXECUTE FUNCTION "enforce_refund_limit"();

UPDATE "Organization" AS organization
SET "nextReceiptNumber" = COALESCE(receipt_max.number, 0) + 1
FROM (
    SELECT "organizationId", MAX("number") AS number
    FROM "Receipt"
    GROUP BY "organizationId"
) AS receipt_max
WHERE organization."id" = receipt_max."organizationId";
