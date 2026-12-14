import { Controller, Get, Query, Req } from '@nestjs/common';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { RequirePermission } from '../authorization/require-permission.decorator';
import { AuditEventsQueryDto } from './dto/audit-events-query.dto';
import { AuditEventsService } from './audit-events.service';

@Controller('audit-events')
export class AuditEventsController {
  constructor(private readonly auditEvents: AuditEventsService) {}

  @Get('summary')
  @RequirePermission('audit.read')
  summary(
    @Query() query: AuditEventsQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.auditEvents.summary(request.authUserId!, query);
  }

  @Get()
  @RequirePermission('audit.read')
  list(
    @Query() query: AuditEventsQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.auditEvents.list(request.authUserId!, query);
  }
}
