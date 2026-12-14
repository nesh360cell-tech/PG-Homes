import { Transform } from "class-transformer";
import {
  IsBoolean,
  IsEmail,
  IsInt,
  IsOptional,
  IsString,
  Length,
  Matches,
  Max,
  MaxLength,
  Min,
} from "class-validator";

function trim(value: unknown): unknown {
  return typeof value === "string" ? value.trim() : value;
}

export class SaveEmailIntegrationDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 100)
  @Matches(/^[^\r\n<>"]+$/, {
    message: "senderName contains invalid characters",
  })
  senderName!: string;

  @Transform(({ value }) => trim(value))
  @IsEmail()
  @MaxLength(254)
  fromEmail!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 253)
  @Matches(/^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$/, {
    message: "host must be a valid host name or IP address",
  })
  host!: string;

  @IsInt()
  @Min(1)
  @Max(65535)
  port!: number;

  /** true = implicit TLS (usually port 465); false = STARTTLS (usually 587). */
  @IsBoolean()
  secure!: boolean;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 255)
  username?: string;

  /** Omit to keep the stored password. Never returned by the API. */
  @IsOptional()
  @IsString()
  @Length(1, 500)
  password?: string;
}

export class TestEmailIntegrationDto {
  /** Defaults to the signed-in user's own email address. */
  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsEmail()
  @MaxLength(254)
  to?: string;
}

export class SaveWhatsAppIntegrationDto {
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  @Matches(/^\d+$/)
  wabaId!: string;

  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  @Matches(/^\d+$/)
  phoneNumberId!: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 4096)
  accessToken?: string;

  @IsOptional()
  @Transform(({ value }) => (value === undefined ? "v21.0" : trim(value)))
  @IsString()
  @Matches(/^v\d+\.\d+$/)
  apiVersion = "v21.0";
}

