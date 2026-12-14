import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsEnum,
  IsIn,
  IsOptional,
  IsString,
  Length,
  Matches,
} from 'class-validator';
import { SubscriptionStatus } from "../../prisma/generated-prisma";
import { PageQueryDto } from '../../common/pagination-query.dto';

function trim(value: unknown): unknown {
  return typeof value === 'string' ? value.trim() : value;
}

export class SuperAdminPageQueryDto extends PageQueryDto {}

export class PlanQueryDto extends SuperAdminPageQueryDto {
  @IsOptional()
  @Transform(({ value }) =>
    value === 'true' ? true : value === 'false' ? false : value,
  )
  @IsBoolean()
  isActive?: boolean;
}

export class SubscriptionQueryDto extends SuperAdminPageQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  organizationId?: string;

  @IsOptional()
  @IsEnum(SubscriptionStatus)
  status?: SubscriptionStatus;
}

export class UsageQueryDto extends SuperAdminPageQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  organizationId?: string;
}

export class OrganizationStatusDto {
  @IsBoolean()
  isActive!: boolean;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class CreatePlanDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Matches(/^[a-z0-9][a-z0-9._-]{1,63}$/)
  key!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(2, 120)
  name!: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 1000)
  description?: string;

  @IsString()
  @Matches(/^(0|[1-9]\d{0,14})$/)
  pricePaise!: string;

  @IsOptional()
  @IsIn(['INR'])
  currency?: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 32)
  interval!: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}

export class UpdatePlanDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(2, 120)
  name?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 1000)
  description?: string | null;

  @IsOptional()
  @IsString()
  @Matches(/^(0|[1-9]\d{0,14})$/)
  pricePaise?: string;

  @IsOptional()
  @IsIn(['INR'])
  currency?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 32)
  interval?: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}

export class CreateSubscriptionDto {
  @IsString()
  @Length(1, 64)
  organizationId!: string;

  @IsString()
  @Length(1, 64)
  planId!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class CancelSubscriptionDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class OrganizationQueryDto extends SuperAdminPageQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 100)
  search?: string;
}
