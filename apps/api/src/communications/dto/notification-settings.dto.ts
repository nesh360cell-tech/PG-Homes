import { Transform } from "class-transformer";
import {
  ArrayMaxSize,
  IsArray,
  IsBoolean,
  IsInt,
  IsOptional,
  IsString,
  Length,
  Max,
  MaxLength,
  Min,
} from "class-validator";

function trim(value: unknown): unknown {
  return typeof value === "string" ? value.trim() : value;
}

export class NotificationSettingsDto {
  @IsOptional()
  @IsBoolean()
  emailWelcomeEnabled?: boolean;

  @IsOptional()
  @IsBoolean()
  emailRentInvoiceEnabled?: boolean;

  @IsOptional()
  @IsBoolean()
  emailRentReminderEnabled?: boolean;

  @IsOptional()
  @IsBoolean()
  whatsappWelcomeEnabled?: boolean;

  @IsOptional()
  @IsBoolean()
  whatsappRentReminderEnabled?: boolean;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(5)
  @IsInt({ each: true })
  @Min(-30, { each: true })
  @Max(30, { each: true })
  reminderOffsetsDays?: number[];

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(23)
  sendHour?: number;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @Length(1, 64)
  timezone?: string;

  @IsOptional()
  @Transform(({ value }) => trim(value))
  @IsString()
  @MaxLength(5000)
  paymentInstructions?: string | null;
}
