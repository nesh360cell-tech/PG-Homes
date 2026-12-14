import { Transform } from 'class-transformer';
import {
  IsDateString,
  IsEnum,
  IsIn,
  IsOptional,
  IsString,
  Length,
} from 'class-validator';
import { IntakeRequestStatus, LeadStatus } from '../../prisma/generated-prisma';
import { PageQueryDto } from '../../common/pagination-query.dto';

export enum IntakeWorkspaceTab {
  ENQUIRIES = 'ENQUIRIES',
  APPLICATIONS = 'APPLICATIONS',
  SHORTLISTED = 'SHORTLISTED',
  CONVERTED = 'CONVERTED',
  FOLLOW_UPS = 'FOLLOW_UPS',
}

const WORKSPACE_STATUSES = [
  ...Object.values(LeadStatus),
  ...Object.values(IntakeRequestStatus),
];

export class IntakeWorkspaceQueryDto extends PageQueryDto {
  @IsOptional()
  @IsEnum(IntakeWorkspaceTab)
  tab: IntakeWorkspaceTab = IntakeWorkspaceTab.ENQUIRIES;

  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 120)
  search?: string;

  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 64)
  source?: string;

  @IsOptional()
  @IsIn(WORKSPACE_STATUSES)
  status?: string;

  @IsOptional()
  @IsDateString()
  dateFrom?: string;

  @IsOptional()
  @IsDateString()
  dateTo?: string;
}

export class ConvertLeadToTenantDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 64)
  bedId!: string;

  @IsDateString()
  moveInDate!: string;
}
