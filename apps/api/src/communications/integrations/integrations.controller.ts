import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Post,
  Put,
  Req,
} from "@nestjs/common";
import { AuthenticatedRequest } from "../../auth/authenticated-request";
import { RequirePermission } from "../../authorization/require-permission.decorator";
import {
  SaveEmailIntegrationDto,
  SaveWhatsAppIntegrationDto,
  TestEmailIntegrationDto,
} from "../dto/integrations.dto";
import { IntegrationsService } from "./integrations.service";

@Controller("integrations/communications")
export class IntegrationsController {
  constructor(private readonly integrations: IntegrationsService) {}

  @Get()
  @RequirePermission("integrations.manage")
  status() {
    return this.integrations.getStatus();
  }

  @Put("email")
  @RequirePermission("integrations.manage")
  saveEmail(
    @Body() input: SaveEmailIntegrationDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.integrations.saveEmail(input, request.authUserId!);
  }

  @Post("email/test")
  @HttpCode(200)
  @RequirePermission("integrations.manage")
  testEmail(
    @Body() input: TestEmailIntegrationDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.integrations.testEmail(input, request.authUserId!);
  }

  @Delete("email")
  @RequirePermission("integrations.manage")
  disconnectEmail(@Req() request: AuthenticatedRequest) {
    return this.integrations.disconnectEmail(request.authUserId!);
  }

  @Put("whatsapp")
  @RequirePermission("integrations.manage")
  saveWhatsApp(
    @Body() input: SaveWhatsAppIntegrationDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.integrations.saveWhatsApp(input, request.authUserId!);
  }

  @Post("whatsapp/test")
  @HttpCode(200)
  @RequirePermission("integrations.manage")
  testWhatsApp(@Req() request: AuthenticatedRequest) {
    return this.integrations.testWhatsApp(request.authUserId!);
  }

  @Delete("whatsapp")
  @RequirePermission("integrations.manage")
  disconnectWhatsApp(@Req() request: AuthenticatedRequest) {
    return this.integrations.disconnectWhatsApp(request.authUserId!);
  }

  @Post("whatsapp/templates/submit")
  @HttpCode(200)
  @RequirePermission("integrations.manage")
  submitWhatsAppTemplates(@Req() request: AuthenticatedRequest) {
    return this.integrations.submitWhatsAppTemplates(request.authUserId!);
  }

  @Post("whatsapp/templates/sync")
  @HttpCode(200)
  @RequirePermission("integrations.manage")
  syncWhatsAppTemplates(@Req() request: AuthenticatedRequest) {
    return this.integrations.syncWhatsAppTemplates(request.authUserId!);
  }
}
