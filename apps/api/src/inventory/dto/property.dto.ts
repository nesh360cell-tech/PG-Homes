import { Transform } from "class-transformer";
import {
  IsEmail,
  IsEnum,
  IsBoolean,
  IsOptional,
  IsString,
  IsUrl,
  Length,
  MaxLength,
} from "class-validator";
import { PaginationQueryDto } from "../../common/pagination-query.dto";
import { PropertyType } from "../../prisma/generated-prisma";

export class PropertyQueryDto extends PaginationQueryDto {}

export class CreatePropertyDto {
  @Transform(({ value }) => (typeof value === "string" ? value.trim() : value))
  @IsString()
  @Length(2, 120)
  name!: string;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  address?: string;

  @Transform(({ value }) =>
    typeof value === "string" ? value.trim() || null : value,
  )
  @IsOptional()
  @IsString()
  @IsUrl({ protocols: ["https"], require_protocol: true })
  @MaxLength(2048)
  imageUrl?: string | null;

  @IsOptional()
  @IsEnum(PropertyType)
  type?: PropertyType | null;
}

export class UpdatePropertyDto {
  @Transform(({ value }) => (typeof value === "string" ? value.trim() : value))
  @IsOptional()
  @IsString()
  @Length(2, 120)
  name?: string;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  address?: string | null;

  @Transform(({ value }) =>
    typeof value === "string" ? value.trim() || null : value,
  )
  @IsOptional()
  @IsString()
  @IsUrl({ protocols: ["https"], require_protocol: true })
  @MaxLength(2048)
  imageUrl?: string | null;

  @IsOptional()
  @IsEnum(PropertyType)
  type?: PropertyType | null;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @IsBoolean()
  isPublished?: boolean;
}

export class UpdatePropertyLinksDto {
  @Transform(({ value }) =>
    typeof value === "string" ? value.trim() || null : value,
  )
  @IsOptional()
  @IsString()
  @IsUrl({ protocols: ["https"], require_protocol: true })
  @MaxLength(2048)
  googleSheetUrl?: string | null;

  @Transform(({ value }) =>
    typeof value === "string" ? value.trim() || null : value,
  )
  @IsOptional()
  @IsString()
  @IsUrl({ protocols: ["https"], require_protocol: true })
  @MaxLength(2048)
  googleFormUrl?: string | null;

  @Transform(({ value }) =>
    typeof value === "string" ? value.trim() || null : value,
  )
  @IsOptional()
  @IsString()
  @IsEmail()
  @MaxLength(254)
  notificationEmail?: string | null;
}

export class DeleteEmptyPropertyDto {
  @Transform(({ value }) => (typeof value === "string" ? value.trim() : value))
  @IsString()
  @Length(3, 500)
  reason!: string;
}
