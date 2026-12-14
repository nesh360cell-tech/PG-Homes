import { Body, Controller, Get, Param, Put, Req } from "@nestjs/common";
import { AuthenticatedRequest } from "../../auth/authenticated-request";
import { RequirePermission } from "../../authorization/require-permission.decorator";
import { NotificationSettingsDto } from "../dto/notification-settings.dto";
import { NotificationSettingsService } from "./notification-settings.service";

@Controller("notification-settings")
export class NotificationSettingsController {
  constructor(private readonly settings: NotificationSettingsService) {}

  @Get()
  @RequirePermission("integrations.manage")
  getOrganizationDefault() {
    return this.settings.getOrganizationDefault();
  }

  @Put()
  @RequirePermission("integrations.manage")
  putOrganizationDefault(
    @Body() input: NotificationSettingsDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.settings.putOrganizationDefault(input, request.authUserId!);
  }

  @Get("properties/:propertyId")
  @RequirePermission("integrations.manage", {
    propertyIdSource: "params",
    propertyIdKey: "propertyId",
  })
  getPropertyOverride(@Param("propertyId") propertyId: string) {
    return this.settings.getPropertyOverride(propertyId);
  }

  @Put("properties/:propertyId")
  @RequirePermission("integrations.manage", {
    propertyIdSource: "params",
    propertyIdKey: "propertyId",
  })
  putPropertyOverride(
    @Param("propertyId") propertyId: string,
    @Body() input: NotificationSettingsDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.settings.putPropertyOverride(
      propertyId,
      input,
      request.authUserId!,
    );
  }
}
