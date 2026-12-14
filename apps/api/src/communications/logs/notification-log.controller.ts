import { Controller, Get, Param, Post, Query, Req } from "@nestjs/common";
import { AuthenticatedRequest } from "../../auth/authenticated-request";
import { RequirePermission } from "../../authorization/require-permission.decorator";
import { NotificationLogQueryDto } from "../dto/notification-log.dto";
import { NotificationsService } from "../notifications.service";
import { NotificationLogService } from "./notification-log.service";

@Controller("notifications")
export class NotificationLogController {
  constructor(
    private readonly logs: NotificationLogService,
    private readonly notifications: NotificationsService,
  ) {}

  @Get()
  @RequirePermission("notifications.view", {
    propertyIdSource: "query",
  })
  list(
    @Query() query: NotificationLogQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.logs.list(request.authUserId!, query);
  }

  @Post(":id/retry")
  @RequirePermission("notifications.retry")
  retry(@Param("id") id: string, @Req() request: AuthenticatedRequest) {
    return this.notifications.retry(id, request.authUserId!);
  }
}
