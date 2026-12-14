import {
  Body,
  Controller,
  Get,
  Param,
  Patch,
  Post,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { SessionAuthGuard } from '../auth/session-auth.guard';
import { RequirePermission } from '../authorization/require-permission.decorator';
import { SuperAdminGuard } from '../super-admin/super-admin.guard';
import {
  ChangeSupportTicketStatusDto,
  CreateSupportTicketDto,
  CreateSupportTicketMessageDto,
  SuperAdminSupportTicketQueryDto,
  SupportTicketQueryDto,
} from './dto/support-ticket.dto';
import { SupportTicketsService } from './support-tickets.service';

@Controller('support-tickets')
export class SupportTicketsController {
  constructor(private readonly supportTickets: SupportTicketsService) {}

  @Get()
  @RequirePermission('support.ticket.read')
  list(
    @Query() query: SupportTicketQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.supportTickets.listOrganizationTickets(
      query,
      request.authUserId!,
    );
  }

  @Post()
  @RequirePermission('support.ticket.create')
  create(
    @Body() input: CreateSupportTicketDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.supportTickets.createOrganizationTicket(
      input,
      request.authUserId!,
    );
  }

  @Post(':ticketId/messages')
  @RequirePermission('support.ticket.reply')
  reply(
    @Param('ticketId') ticketId: string,
    @Body() input: CreateSupportTicketMessageDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.supportTickets.replyOrganizationTicket(
      ticketId,
      input,
      request.authUserId!,
    );
  }
}

@Controller('super-admin/support-tickets')
@UseGuards(SessionAuthGuard, SuperAdminGuard)
export class SuperAdminSupportTicketsController {
  constructor(private readonly supportTickets: SupportTicketsService) {}

  @Get()
  list(
    @Query() query: SuperAdminSupportTicketQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.supportTickets.listAllTickets(query, request.authUserId!);
  }

  @Post(':ticketId/messages')
  reply(
    @Param('ticketId') ticketId: string,
    @Body() input: CreateSupportTicketMessageDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.supportTickets.replyAsSuperAdmin(
      ticketId,
      input,
      request.authUserId!,
    );
  }

  @Patch(':ticketId/status')
  changeStatus(
    @Param('ticketId') ticketId: string,
    @Body() input: ChangeSupportTicketStatusDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.supportTickets.changeStatus(
      ticketId,
      input,
      request.authUserId!,
    );
  }
}
