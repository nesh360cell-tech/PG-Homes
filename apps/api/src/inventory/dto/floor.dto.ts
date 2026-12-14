import { Transform, Type } from 'class-transformer';
import { IsBoolean, IsInt, IsOptional, IsString, Length } from 'class-validator';
import { PaginationQueryDto } from '../../common/pagination-query.dto';

export class FloorQueryDto extends PaginationQueryDto {}

export class CreateFloorDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString()
  @Length(1, 80)
  name!: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  level?: number;
}

export class UpdateFloorDto {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsOptional()
  @IsString()
  @Length(1, 80)
  name?: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  level?: number | null;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;
}
