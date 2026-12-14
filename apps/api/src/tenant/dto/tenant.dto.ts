import { Transform } from "class-transformer";
import {
  IsBoolean,
  IsDateString,
  IsEmail,
  IsOptional,
  IsString,
  Length,
  MaxLength,
} from "class-validator";
import { PageQueryDto } from "../../common/pagination-query.dto";

function trimString(value: unknown): unknown {
  return typeof value === "string" ? value.trim() : value;
}

function normalizeEmail(value: unknown): unknown {
  return typeof value === "string" ? value.trim().toLowerCase() : value;
}

export class TenantListQueryDto extends PageQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  propertyId?: string;
}

export class CreateTenantDto {
  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(1, 80)
  firstName!: string;

  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(1, 80)
  lastName!: string;

  @Transform(({ value }) => normalizeEmail(value))
  @IsOptional()
  @IsEmail()
  @MaxLength(254)
  email?: string;

  @Transform(({ value }) => trimString(value))
  @IsOptional()
  @IsString()
  @Length(1, 32)
  phone?: string;

  @IsOptional()
  @IsDateString()
  dateOfBirth?: string;

  @IsString()
  @Length(1, 64)
  propertyId!: string;
}

export class UpdateTenantDto {
  @Transform(({ value }) => trimString(value))
  @IsOptional()
  @IsString()
  @Length(1, 80)
  firstName?: string;

  @Transform(({ value }) => trimString(value))
  @IsOptional()
  @IsString()
  @Length(1, 80)
  lastName?: string;

  @Transform(({ value }) => normalizeEmail(value))
  @IsOptional()
  @IsEmail()
  @MaxLength(254)
  email?: string;

  @Transform(({ value }) => trimString(value))
  @IsOptional()
  @IsString()
  @Length(1, 32)
  phone?: string;

  @IsOptional()
  @IsDateString()
  dateOfBirth?: string | null;

  @IsOptional()
  @IsString()
  @Length(1, 64)
  propertyId?: string;
}

export class InviteResidentDto {
  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class PaymentReminderDto {
  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(1, 64)
  invoiceId!: string;
}

export class CommunicationPreferencesDto {
  @IsOptional()
  @IsBoolean()
  whatsappConsent?: boolean;

  @IsOptional()
  @IsBoolean()
  emailOptOut?: boolean;
}

export class AcceptResidentInvitationDto {
  @IsString()
  @Length(40, 128)
  token!: string;

  @IsString()
  @Length(12, 128)
  password!: string;
}
