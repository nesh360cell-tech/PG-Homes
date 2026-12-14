import {
  Body,
  Controller,
  Get,
  Param,
  Patch,
  Post,
  Query,
  Req,
  UseGuards,
} from "@nestjs/common";
import { RawBodyRequest } from "@nestjs/common";
import { Request } from "express";
import { SessionAuthGuard } from "../auth/session-auth.guard";
import { AuthenticatedRequest } from "../auth/authenticated-request";
import { PageQueryDto } from "../common/pagination-query.dto";
import {
  AddSettlementDeductionsDto,
  BillingSettingsDto,
  CompleteManualRefundDto,
  CreatePaymentOrderDto,
  CreateRefundDto,
  RecordManualPaymentDto,
  SettlementReasonDto,
} from "./dto/billing.dto";
import { BillingListQueryDto } from "./dto/billing-list.dto";
import { BillingService } from "./billing.service";

@Controller()
@UseGuards(SessionAuthGuard)
export class BillingController {
  constructor(private readonly billing: BillingService) {}

  @Get("invoices")
  listInvoices(
    @Query() query: BillingListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.listInvoices(request.authUserId!, query);
  }

  @Get("payments")
  listPayments(
    @Query() query: BillingListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.listPayments(request.authUserId!, query);
  }

  @Get("refunds")
  listRefunds(
    @Query() query: BillingListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.listRefunds(request.authUserId!, query);
  }

  @Get("invoices/:invoiceId")
  getInvoice(
    @Param("invoiceId") invoiceId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.getInvoice(invoiceId, request.authUserId!);
  }

  @Patch("billing/settings")
  updateSettings(
    @Body() input: BillingSettingsDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.updateSettings(
      input,
      request.authUserId!,
      input.reason,
    );
  }

  @Post("payments/create")
  createPaymentOrder(
    @Body() input: CreatePaymentOrderDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.createPaymentOrder(input, request.authUserId!);
  }

  @Post("payments/record")
  recordManualPayment(
    @Body() input: RecordManualPaymentDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.recordManualPayment(input, request.authUserId!);
  }

  @Post("refunds")
  requestRefund(
    @Body() input: CreateRefundDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.requestRefund(input, request.authUserId!);
  }

  @Post("refunds/:refundId/complete")
  completeManualRefund(
    @Param("refundId") refundId: string,
    @Body() input: CompleteManualRefundDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.completeManualRefund(
      refundId,
      input.referenceNumber,
      input.reason,
      request.authUserId!,
    );
  }

  @Get("receipts")
  listReceipts(
    @Query() query: PageQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.listReceipts(
      request.authUserId!,
      query.page,
      query.limit,
    );
  }

  @Get("receipts/:receiptId")
  getReceipt(
    @Param("receiptId") receiptId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.getReceipt(receiptId, request.authUserId!);
  }

  @Post("deposit-settlements/:settlementId/deductions")
  addSettlementDeductions(
    @Param("settlementId") settlementId: string,
    @Body() input: AddSettlementDeductionsDto,
    @Req() request: AuthenticatedRequest,
  ) {
    const reason =
      input.deductions.map((deduction) => deduction.reason).join("; ") ||
      "No additional deductions";
    return this.billing.addSettlementDeductions(
      settlementId,
      input,
      reason,
      request.authUserId!,
    );
  }

  @Post("deposit-settlements/:settlementId/approve")
  approveSettlement(
    @Param("settlementId") settlementId: string,
    @Body() input: SettlementReasonDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.approveSettlement(
      settlementId,
      input.reason,
      request.authUserId!,
    );
  }

  @Post("deposit-settlements/:settlementId/cancel")
  cancelSettlement(
    @Param("settlementId") settlementId: string,
    @Body() input: SettlementReasonDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.cancelSettlement(
      settlementId,
      input.reason,
      request.authUserId!,
    );
  }

  @Post("allocations/:allocationId/deposit-settlement")
  recreateSettlementDraft(
    @Param("allocationId") allocationId: string,
    @Body() input: SettlementReasonDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.billing.recreateSettlementDraft(
      allocationId,
      input.reason,
      request.authUserId!,
    );
  }
}

@Controller()
export class RazorpayWebhookController {
  constructor(private readonly billing: BillingService) {}

  @Post("payments/webhook")
  processWebhook(@Req() request: RawBodyRequest<Request>) {
    return this.billing.processWebhook(
      request.rawBody,
      this.header(request.headers["x-razorpay-event-id"]),
      this.header(request.headers["x-razorpay-signature"]),
    );
  }

  private header(value: string | string[] | undefined): string | undefined {
    return Array.isArray(value) ? value[0] : value;
  }
}
