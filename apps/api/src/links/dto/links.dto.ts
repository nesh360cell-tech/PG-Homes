import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsEnum,
  IsOptional,
  IsString,
  IsUrl,
  Length,
  MaxLength,
} from 'class-validator';
import { PageQueryDto } from '../../common/pagination-query.dto';
import { LinkType } from '../../prisma/generated-prisma';

function trim(value: unknown): unknown {
  return typeof value === 'string' ? value.trim() : value;
}

export class LinkListQueryDto extends PageQueryDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 120)
  search?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  propertyId?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  categoryId?: string;

  @IsOptional()
  @IsEnum(LinkType)
  type?: LinkType;

  @IsOptional()
  @Transform(({ value }) =>
    value === 'true' ? true : value === 'false' ? false : value,
  )
  @IsBoolean()
  isFavourite?: boolean;
}

export class CreateLinkDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 120)
  title!: string;

  @IsEnum(LinkType)
  type!: LinkType;

  @Transform(({ value }) => trim(value))
  @IsString()
  @IsUrl({ protocols: ['http', 'https'], require_protocol: true })
  @MaxLength(2048)
  url!: string;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @Length(1, 64)
  propertyId?: string | null;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @Length(1, 64)
  categoryId?: string | null;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @MaxLength(1000)
  description?: string | null;

  @IsOptional()
  @Transform(({ value }) =>
    value === 'true' ? true : value === 'false' ? false : value,
  )
  @IsBoolean()
  isFavourite?: boolean;
}

export class UpdateLinkDto {
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 120)
  title?: string;

  @IsOptional()
  @IsEnum(LinkType)
  type?: LinkType;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @IsUrl({ protocols: ['http', 'https'], require_protocol: true })
  @MaxLength(2048)
  url?: string;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @Length(1, 64)
  propertyId?: string | null;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @Length(1, 64)
  categoryId?: string | null;

  @IsOptional()
  @Transform(({ value }) => (value === null ? null : trim(value)))
  @IsString()
  @MaxLength(1000)
  description?: string | null;

  @IsOptional()
  @IsBoolean()
  isFavourite?: boolean;
}

export class LinkCategoryDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  name!: string;
}
