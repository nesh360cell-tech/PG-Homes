import { Transform } from 'class-transformer';
import {
  IsDateString,
  IsEnum,
  IsOptional,
  IsObject,
  IsString,
  Length,
  MaxLength,
  Validate,
  ValidationArguments,
  ValidatorConstraint,
  ValidatorConstraintInterface,
} from 'class-validator';
import {
  ChangeRequestAction,
  ChangeRequestEntityType,
  ChangeRequestStatus,
} from '../../prisma/generated-prisma';
import { PaginationQueryDto } from '../../common/pagination-query.dto';

export class CreateChangeRequestDto {
  @IsString()
  @Length(1, 64)
  propertyId!: string;

  @IsEnum(ChangeRequestEntityType)
  entityType!: ChangeRequestEntityType;

  @IsString()
  @Length(1, 64)
  entityId!: string;

  @IsEnum(ChangeRequestAction)
  action!: ChangeRequestAction;

  @IsOptional()
  @IsObject()
  proposedValues?: Record<string, unknown>;

  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

@ValidatorConstraint({ name: 'changeRequestDateRange', async: false })
class ChangeRequestDateRangeConstraint
  implements ValidatorConstraintInterface
{
  validate(to: string | undefined, args: ValidationArguments): boolean {
    const { from } = args.object as { from?: string };
    return !from || !to || new Date(from).getTime() <= new Date(to).getTime();
  }

  defaultMessage(): string {
    return 'from must be on or before to';
  }
}

export class ChangeRequestQueryDto extends PaginationQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  propertyId?: string;

  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsOptional()
  @IsString()
  @MaxLength(120)
  search?: string;

  @IsOptional()
  @IsEnum(ChangeRequestAction)
  action?: ChangeRequestAction;

  @IsOptional()
  @IsEnum(ChangeRequestStatus)
  status?: ChangeRequestStatus;

  @IsOptional()
  @IsDateString({ strict: true })
  from?: string;

  @IsOptional()
  @IsDateString({ strict: true })
  @Validate(ChangeRequestDateRangeConstraint)
  to?: string;
}

export class ChangeRequestScopeQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  propertyId?: string;
}

export class ReviewChangeRequestDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}
