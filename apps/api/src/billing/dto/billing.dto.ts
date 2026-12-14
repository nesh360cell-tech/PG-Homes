import { Transform, Type } from 'class-transformer';
import {
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  Length,
  Matches,
  Max,
  Min,
  ValidateNested,
} from 'class-validator';
import { SettlementDeductionType } from "../../prisma/generated-prisma";

const PAISE_PATTERN = /^(?:0|[1-9]\d{0,14})$/;

function trim(value: unknown): unknown {
  return typeof value === 'string' ? value.trim() : value;
}

export class CreatePaymentOrderDto {
  @IsString()
  @Length(1, 64)
  invoiceId!: string;

  @IsString()
  @Matches(/^[A-Za-z0-9._:-]{8,100}$/)
  idempotencyKey!: string;

  @IsOptional()
  @IsString()
  @Matches(PAISE_PATTERN)
  amountPaise?: string;
}

export class BillingSettingsDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;

  @IsOptional()
  @IsBoolean()
  allowPartialPayments?: boolean;

  @IsOptional()
  @IsString()
  @Matches(/^[1-9]\d{0,14}$/)
  minPartialAmountPaise?: string;

  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(100)
  maxPartialPaymentsPerInvoice?: number;

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(31)
  rentInvoiceLeadDays?: number;

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(90)
  invoiceGraceDays?: number;

  @IsOptional()
  @IsInt()
  @Min(1)
  @Max(90)
  depositSettlementDeadlineDays?: number;
}

export class CreateRefundDto {
  @IsString()
  @Length(1, 64)
  paymentId!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;

  @IsOptional()
  @IsIn(['RAZORPAY', 'CASH', 'BANK'])
  method?: 'RAZORPAY' | 'CASH' | 'BANK';

  @IsOptional()
  @IsString()
  @Length(1, 100)
  referenceNumber?: string;

  @IsString()
  @Matches(/^[A-Za-z0-9._:-]{8,100}$/)
  idempotencyKey!: string;
}

export class SettlementDeductionDto {
  @IsIn(Object.values(SettlementDeductionType))
  type!: SettlementDeductionType;

  @IsString()
  @Matches(/^[1-9]\d{0,14}$/)
  amountPaise!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 500)
  note?: string;
}

export class AddSettlementDeductionsDto {
  @IsArray()
  @ArrayMaxSize(50)
  @ValidateNested({ each: true })
  @Type(() => SettlementDeductionDto)
  deductions!: SettlementDeductionDto[];
}

export class SettlementReasonDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class CompleteManualRefundDto extends SettlementReasonDto {
  @IsString()
  @Length(1, 100)
  referenceNumber!: string;
}

export class RecordManualPaymentDto {
  @IsString()
  @Length(1, 64)
  invoiceId!: string;

  @IsIn(['CASH', 'BANK'])
  method!: 'CASH' | 'BANK';

  @IsString()
  @Length(1, 100)
  referenceNumber!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}
