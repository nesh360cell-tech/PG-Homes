import { Transform } from 'class-transformer';
import {
  IsEnum,
  IsOptional,
  IsString,
  Length,
} from 'class-validator';
import {
  SupportTicketPriority,
  SupportTicketStatus,
} from "../../prisma/generated-prisma";
import { PageQueryDto } from '../../common/pagination-query.dto';

function trim(value: unknown): unknown {
  return typeof value === 'string' ? value.trim() : value;
}

export class SupportTicketQueryDto extends PageQueryDto {
  @IsOptional()
  @IsEnum(SupportTicketStatus)
  status?: SupportTicketStatus;

  @IsOptional()
  @IsEnum(SupportTicketPriority)
  priority?: SupportTicketPriority;
}

export class SuperAdminSupportTicketQueryDto extends SupportTicketQueryDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  organizationId?: string;
}

export class CreateSupportTicketDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 200)
  subject!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 10000)
  message!: string;

  @IsOptional()
  @IsEnum(SupportTicketPriority)
  priority?: SupportTicketPriority;
}

export class CreateSupportTicketMessageDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 10000)
  body!: string;
}

export class ChangeSupportTicketStatusDto {
  @IsEnum(SupportTicketStatus)
  status!: SupportTicketStatus;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}
