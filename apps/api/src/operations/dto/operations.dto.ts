import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsEmail,
  IsEnum,
  IsOptional,
  IsString,
  IsDateString,
  IsInt,
  Length,
  Matches,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import {
  BookingStatus,
  ComplaintPriority,
  ComplaintStatus,
  ExpenseStatus,
  LeadStatus,
} from "../../prisma/generated-prisma";
import { PageQueryDto } from '../../common/pagination-query.dto';

function trim(value: unknown): unknown {
  return typeof value === 'string' ? value.trim() : value;
}

export class OperationsPageQueryDto extends PageQueryDto {}

export class ComplaintListQueryDto extends OperationsPageQueryDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 120)
  search?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 80)
  category?: string;

  @IsOptional()
  @IsEnum(ComplaintPriority)
  priority?: ComplaintPriority;

  @IsOptional()
  @IsEnum(ComplaintStatus)
  status?: ComplaintStatus;

  @IsOptional()
  @Transform(({ value }) =>
    value === 'true' ? true : value === 'false' ? false : value,
  )
  @IsBoolean()
  overdue?: boolean;
}

export class LeadListQueryDto extends OperationsPageQueryDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 120)
  search?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  source?: string;

  @IsOptional()
  @IsEnum(LeadStatus)
  status?: LeadStatus;

  @IsOptional()
  @Transform(({ value }) =>
    value === 'true' ? true : value === 'false' ? false : value,
  )
  @IsBoolean()
  followUpOnly?: boolean;

  @IsOptional()
  @IsDateString()
  dateFrom?: string;

  @IsOptional()
  @IsDateString()
  dateTo?: string;
}

export class CreateComplaintDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 160)
  subject!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 5000)
  description!: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 80)
  category?: string;

  @IsOptional()
  @IsEnum(ComplaintPriority)
  priority?: ComplaintPriority;
}

export class UpdateComplaintDto {
  @IsOptional()
  @IsEnum(ComplaintStatus)
  status?: ComplaintStatus;

  @IsOptional()
  @IsEnum(ComplaintPriority)
  priority?: ComplaintPriority;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @Length(1, 64)
  assigneeUserId?: string | null;
}

export class CreateComplaintMessageDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 5000)
  body!: string;
}

export class UpdateComplaintSlaDto {
  @IsInt()
  @Min(1)
  @Max(720)
  complaintSlaHours!: number;
}

export class CreateVisitorDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(2, 160)
  name!: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Matches(/^\+?[0-9 ()-]{7,20}$/)
  phone?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @MaxLength(1000)
  purpose?: string;

  @IsOptional()
  @IsString()
  @Length(1, 64)
  tenantId?: string;

  @IsOptional()
  @IsDateString()
  expectedAt?: string;
}

export class VisitorTransitionDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class CreateNoticeDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 180)
  title!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 10000)
  body!: string;

  @IsOptional()
  @IsDateString()
  expiresAt?: string;

  @IsOptional()
  @IsBoolean()
  publishNow?: boolean;
}

export class UpdateNoticeDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 180)
  title?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 10000)
  body?: string;

  @IsOptional()
  @IsDateString()
  expiresAt?: string | null;

  @IsOptional()
  @IsBoolean()
  publishNow?: boolean;
}

export class CreateLeadDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(2, 160)
  name!: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsEmail()
  @MaxLength(254)
  email?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Matches(/^\+?[0-9 ()-]{7,20}$/)
  phone?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @MaxLength(5000)
  notes?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  source?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @MaxLength(240)
  requirement?: string;

  @IsOptional()
  @IsDateString()
  followUpAt?: string;
}

export class UpdateLeadDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(2, 160)
  name?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsEmail()
  @MaxLength(254)
  email?: string | null;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Matches(/^\+?[0-9 ()-]{7,20}$/)
  phone?: string | null;

  @IsOptional()
  @IsEnum(LeadStatus)
  status?: LeadStatus;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @MaxLength(5000)
  notes?: string;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @Length(1, 64)
  source?: string | null;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @MaxLength(240)
  requirement?: string | null;

  @IsOptional()
  @IsDateString()
  followUpAt?: string | null;
}

export class CreateBookingDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  leadId?: string;

  @IsOptional()
  @IsDateString()
  requestedMoveIn?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @MaxLength(5000)
  notes?: string;
}

export class UpdateBookingDto {
  @IsOptional()
  @IsEnum(BookingStatus)
  status?: BookingStatus;

  @IsOptional()
  @IsDateString()
  requestedMoveIn?: string | null;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @MaxLength(5000)
  notes?: string | null;
}

export class CreateExpenseDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  description!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(2, 100)
  category!: string;

  @IsString()
  @Matches(/^[1-9]\d{0,14}$/)
  amountPaise!: string;

  @IsDateString()
  incurredAt!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class ExpenseTransitionDto {
  @IsEnum(ExpenseStatus)
  status!: ExpenseStatus;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class PublicEnquiryDto {
  @IsString()
  @Length(1, 64)
  propertyId!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(2, 160)
  name!: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsEmail()
  @MaxLength(254)
  email?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Matches(/^\+?[0-9 ()-]{7,20}$/)
  phone?: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 5000)
  message!: string;
}

