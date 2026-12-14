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
import {
  CreateBookingDto,
  CreateComplaintDto,
  CreateComplaintMessageDto,
  ComplaintListQueryDto,
  CreateExpenseDto,
  CreateLeadDto,
  CreateNoticeDto,
  CreateVisitorDto,
  ExpenseTransitionDto,
  LeadListQueryDto,
  OperationsPageQueryDto,
  PublicEnquiryDto,
  UpdateBookingDto,
  UpdateComplaintDto,
  UpdateComplaintSlaDto,
  UpdateLeadDto,
  UpdateNoticeDto,
  VisitorTransitionDto,
} from './dto/operations.dto';
import { OperationsService } from './operations.service';
import { PublicEnquiryRateLimitGuard } from './public-enquiry-rate-limit.guard';

@Controller('properties/:propertyId')
@UseGuards(SessionAuthGuard)
export class OperationsController {
  constructor(private readonly operations: OperationsService) {}

  @Get('complaints')
  listComplaints(
    @Param('propertyId') propertyId: string,
    @Query() query: ComplaintListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.listComplaints(
      propertyId,
      query,
      request.authUserId!,
    );
  }

  @Get('complaints/summary')
  complaintWorkspaceSummary(
    @Param('propertyId') propertyId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.complaintWorkspaceSummary(
      propertyId,
      request.authUserId!,
    );
  }

  @Get('complaints/assignees')
  listComplaintAssignees(
    @Param('propertyId') propertyId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.listComplaintAssignees(
      propertyId,
      request.authUserId!,
    );
  }

  @Patch('complaints/sla')
  updateComplaintSla(
    @Param('propertyId') propertyId: string,
    @Body() input: UpdateComplaintSlaDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateComplaintSla(
      propertyId,
      input,
      request.authUserId!,
    );
  }

  @Post('complaints')
  createComplaint(
    @Param('propertyId') propertyId: string,
    @Body() input: CreateComplaintDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.createComplaint(
      propertyId,
      input,
      request.authUserId!,
    );
  }

  @Get('complaints/:complaintId')
  getComplaint(
    @Param('propertyId') propertyId: string,
    @Param('complaintId') complaintId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.getComplaint(
      propertyId,
      complaintId,
      request.authUserId!,
    );
  }

  @Patch('complaints/:complaintId')
  updateComplaint(
    @Param('propertyId') propertyId: string,
    @Param('complaintId') complaintId: string,
    @Body() input: UpdateComplaintDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateComplaint(
      propertyId,
      complaintId,
      input,
      request.authUserId!,
    );
  }

  @Post('complaints/:complaintId/messages')
  replyToComplaint(
    @Param('propertyId') propertyId: string,
    @Param('complaintId') complaintId: string,
    @Body() input: CreateComplaintMessageDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.replyToComplaint(
      propertyId,
      complaintId,
      input,
      request.authUserId!,
    );
  }

  @Get('visitors')
  listVisitors(
    @Param('propertyId') propertyId: string,
    @Query() query: OperationsPageQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.listVisitors(
      propertyId,
      query,
      request.authUserId!,
    );
  }

  @Post('visitors')
  createVisitor(
    @Param('propertyId') propertyId: string,
    @Body() input: CreateVisitorDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.createVisitor(
      propertyId,
      input,
      request.authUserId!,
    );
  }

  @Post('visitors/:visitorId/check-in')
  checkInVisitor(
    @Param('propertyId') propertyId: string,
    @Param('visitorId') visitorId: string,
    @Body() input: VisitorTransitionDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateVisitorStatus(
      propertyId,
      visitorId,
      'CHECKED_IN',
      input.reason,
      request.authUserId!,
    );
  }

  @Post('visitors/:visitorId/check-out')
  checkOutVisitor(
    @Param('propertyId') propertyId: string,
    @Param('visitorId') visitorId: string,
    @Body() input: VisitorTransitionDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateVisitorStatus(
      propertyId,
      visitorId,
      'CHECKED_OUT',
      input.reason,
      request.authUserId!,
    );
  }

  @Post('visitors/:visitorId/cancel')
  cancelVisitor(
    @Param('propertyId') propertyId: string,
    @Param('visitorId') visitorId: string,
    @Body() input: VisitorTransitionDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateVisitorStatus(
      propertyId,
      visitorId,
      'CANCELLED',
      input.reason,
      request.authUserId!,
    );
  }

  @Get('notices')
  listNotices(
    @Param('propertyId') propertyId: string,
    @Query() query: OperationsPageQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.listNotices(
      propertyId,
      query,
      request.authUserId!,
    );
  }

  @Post('notices')
  createNotice(
    @Param('propertyId') propertyId: string,
    @Body() input: CreateNoticeDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.createNotice(
      propertyId,
      input,
      request.authUserId!,
    );
  }

  @Patch('notices/:noticeId')
  updateNotice(
    @Param('propertyId') propertyId: string,
    @Param('noticeId') noticeId: string,
    @Body() input: UpdateNoticeDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateNotice(
      propertyId,
      noticeId,
      input,
      request.authUserId!,
    );
  }

  @Get('leads')
  listLeads(
    @Param('propertyId') propertyId: string,
    @Query() query: LeadListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.listLeads(propertyId, query, request.authUserId!);
  }

  @Post('leads')
  createLead(
    @Param('propertyId') propertyId: string,
    @Body() input: CreateLeadDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.createLead(propertyId, input, request.authUserId!);
  }

  @Patch('leads/:leadId')
  updateLead(
    @Param('propertyId') propertyId: string,
    @Param('leadId') leadId: string,
    @Body() input: UpdateLeadDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateLead(
      propertyId,
      leadId,
      input,
      request.authUserId!,
    );
  }

  @Get('bookings')
  listBookings(
    @Param('propertyId') propertyId: string,
    @Query() query: OperationsPageQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.listBookings(
      propertyId,
      query,
      request.authUserId!,
    );
  }

  @Post('bookings')
  createBooking(
    @Param('propertyId') propertyId: string,
    @Body() input: CreateBookingDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.createBooking(
      propertyId,
      input,
      request.authUserId!,
    );
  }

  @Patch('bookings/:bookingId')
  updateBooking(
    @Param('propertyId') propertyId: string,
    @Param('bookingId') bookingId: string,
    @Body() input: UpdateBookingDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.updateBooking(
      propertyId,
      bookingId,
      input,
      request.authUserId!,
    );
  }

  @Get('expenses')
  listExpenses(
    @Param('propertyId') propertyId: string,
    @Query() query: OperationsPageQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.listExpenses(
      propertyId,
      query,
      request.authUserId!,
    );
  }

  @Post('expenses')
  createExpense(
    @Param('propertyId') propertyId: string,
    @Body() input: CreateExpenseDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.createExpense(
      propertyId,
      input,
      request.authUserId!,
    );
  }

  @Patch('expenses/:expenseId/status')
  transitionExpense(
    @Param('propertyId') propertyId: string,
    @Param('expenseId') expenseId: string,
    @Body() input: ExpenseTransitionDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.operations.transitionExpense(
      propertyId,
      expenseId,
      input,
      request.authUserId!,
    );
  }
}

@Controller('public')
export class PublicOperationsController {
  constructor(private readonly operations: OperationsService) {}

  @Get('properties')
  listProperties(@Query() query: OperationsPageQueryDto) {
    return this.operations.listPublicProperties(query);
  }

  @Post('enquiry')
  @UseGuards(PublicEnquiryRateLimitGuard)
  createEnquiry(@Body() input: PublicEnquiryDto) {
    return this.operations.createPublicEnquiry(input);
  }
}
