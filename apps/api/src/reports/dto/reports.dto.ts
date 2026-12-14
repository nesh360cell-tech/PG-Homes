import {
  IsEnum,
  IsDateString,
  IsOptional,
  IsString,
  Length,
  Validate,
  ValidationArguments,
  ValidatorConstraint,
  ValidatorConstraintInterface,
} from 'class-validator';
import { Transform } from 'class-transformer';
import { PageQueryDto } from '../../common/pagination-query.dto';
import { PropertyType, ReportRunType } from '../../prisma/generated-prisma';

@ValidatorConstraint({ name: 'reportDateRange', async: false })
class ReportDateRangeConstraint implements ValidatorConstraintInterface {
  validate(to: string | undefined, args: ValidationArguments): boolean {
    const { from } = args.object as ReportQueryDto;
    return !from || !to || new Date(from).getTime() <= new Date(to).getTime();
  }

  defaultMessage(): string {
    return 'from must be on or before to';
  }
}

export class ReportQueryDto {
  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 64)
  propertyId?: string;

  @IsOptional()
  @IsEnum(PropertyType)
  propertyType?: PropertyType;

  @IsOptional()
  @IsDateString({ strict: true })
  from?: string;

  @IsOptional()
  @IsDateString({ strict: true })
  @Validate(ReportDateRangeConstraint)
  to?: string;
}

export class ReportRunListQueryDto extends PageQueryDto {
  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 64)
  propertyId?: string;
}

export class CreateReportRunDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 120)
  name!: string;

  @IsEnum(ReportRunType)
  type!: ReportRunType;

  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 64)
  propertyId?: string;

  @IsDateString({ strict: true })
  from!: string;

  @IsDateString({ strict: true })
  @Validate(ReportDateRangeConstraint)
  to!: string;

  @IsOptional()
  @IsEnum(PropertyType)
  propertyType?: PropertyType;
}
