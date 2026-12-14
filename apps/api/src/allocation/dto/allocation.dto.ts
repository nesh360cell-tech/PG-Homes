import { Transform } from 'class-transformer';
import {
  IsDateString,
  IsOptional,
  IsString,
  Length,
  Matches,
} from 'class-validator';

function trimString(value: unknown): unknown {
  return typeof value === 'string' ? value.trim() : value;
}

export class CreateAllocationDto {
  @IsString()
  @Length(1, 64)
  tenantId!: string;

  @IsString()
  @Length(1, 64)
  bedId!: string;

  @IsOptional()
  @IsString()
  @Matches(/^(?:0|[1-9]\d{0,14})$/)
  depositAmountPaise?: string;

  @IsOptional()
  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(3, 500)
  depositOverrideReason?: string;

  @IsOptional()
  @IsDateString()
  expectedMoveOutDate?: string;
}

export class TransferAllocationDto {
  @IsString()
  @Length(1, 64)
  bedId!: string;

  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(3, 500)
  reason!: string;

  @IsOptional()
  @IsDateString()
  expectedMoveOutDate?: string;
}

export class UpdateExpectedMoveOutDto {
  @IsDateString()
  expectedMoveOutDate!: string;

  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}

export class MoveOutDto {
  @IsString()
  @Length(1, 64)
  tenantId!: string;

  @Transform(({ value }) => trimString(value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}
