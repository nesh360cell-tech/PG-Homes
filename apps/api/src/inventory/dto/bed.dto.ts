import { Transform, Type } from 'class-transformer';
import {
  IsBoolean,
  IsNotEmpty,
  IsOptional,
  IsString,
  Length,
  Matches,
  IsIn,
  IsInt,
} from 'class-validator';
import { PageQueryDto, PaginationQueryDto } from '../../common/pagination-query.dto';

const AMOUNT_PAISE_PATTERN = /^(?:0|[1-9]\d{0,14})$/;

export class BedQueryDto extends PaginationQueryDto {}

export class AvailableBedsQueryDto extends PageQueryDto {
  @IsString()
  @IsNotEmpty()
  @Length(1, 64)
  propertyId!: string;
}

export class EmptyBedsQueryDto {
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @IsIn([2, 3, 4])
  capacity?: number;
}

export class CreateBedDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 40)
  name!: string;

  @IsString()
  @Matches(AMOUNT_PAISE_PATTERN)
  monthlyRentPaise!: string;

  @IsString()
  @Matches(AMOUNT_PAISE_PATTERN)
  depositAmountPaise!: string;
}

export class UpdateBedDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsOptional()
  @IsString()
  @Length(1, 40)
  name?: string;

  @IsOptional()
  @IsString()
  @Matches(AMOUNT_PAISE_PATTERN)
  monthlyRentPaise?: string;

  @IsOptional()
  @IsString()
  @Matches(AMOUNT_PAISE_PATTERN)
  depositAmountPaise?: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}
