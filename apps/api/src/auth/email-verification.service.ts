import {
  Injectable,
  Logger,
  HttpStatus,
} from '@nestjs/common';
import { createTransport } from 'nodemailer';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';

@Injectable()
export class EmailVerificationService {
  private readonly logger = new Logger(EmailVerificationService.name);

  isConfigured(): boolean {
    const port = Number(process.env.SMTP_PORT ?? 587);
    return Boolean(
      process.env.SMTP_HOST &&
        process.env.SMTP_FROM &&
        Number.isInteger(port) &&
        port >= 1 &&
        port <= 65535,
    );
  }

  async sendCode(to: string, code: string): Promise<void> {
    await this.sendMail(
      to,
      'Verify your email address',
      `Your verification code is ${code}. It expires in 10 minutes.`,
    );
  }

  async sendStaffInvitation(to: string, token: string): Promise<void> {
    await this.sendMail(
      to,
      'You have been invited to join a hostel organization',
      [
        'You have been invited to join a hostel organization as a staff member.',
        `Invitation token: ${token}`,
        'To accept, submit this token to POST /api/v1/staff/accept-invitation.',
        'For a new account, include a password of at least 12 characters.',
        'The invitation expires in 24 hours and can only be used once.',
      ].join('\n'),
    );
  }

  async sendResidentInvitation(to: string, token: string): Promise<void> {
    await this.sendMail(
      to,
      'Set up your resident account',
      [
        'You have been invited to access your resident account.',
        `Invitation token: ${token}`,
        'To accept, submit this token and your new password to POST /api/v1/resident-invitations/accept.',
        'The invitation expires in 24 hours and can only be used once.',
      ].join('\n'),
    );
  }

  async sendRentPaymentReminder(
    to: string,
    tenantName: string,
    invoiceNumber: string,
    dueAt: Date | null,
  ): Promise<void> {
    const dueDate = dueAt
      ? dueAt.toISOString().slice(0, 10)
      : 'the stated due date';
    await this.sendMail(
      to,
      'Rent payment reminder',
      [
        `Hello ${tenantName},`,
        '',
        `Rent invoice ${invoiceNumber} remains unpaid. Its due date is ${dueDate}.`,
        'Please sign in to review the invoice and complete payment.',
      ].join('\n'),
    );
  }

  async sendIntakeApproved(to: string): Promise<void> {
    await this.sendMail(
      to,
      'Your Oak Tree Homes application was approved',
      'Your application has been approved. The property team will contact you with move-in details.',
    );
  }

  async sendIntakeCreated(to: string): Promise<void> {
    await this.sendMail(
      to,
      'New Oak Tree Homes intake request',
      'A new valid intake request has arrived. Sign in to review it.',
    );
  }

  async sendIntakeRejected(to: string, reason: string): Promise<void> {
    await this.sendMail(
      to,
      'Update on your Oak Tree Homes application',
      `Your application was not approved.\n\nReason: ${reason}`,
    );
  }

  async sendMoveOutReminder(to: string): Promise<void> {
    await this.sendMail(
      to,
      'Upcoming move-out reminder',
      'Your expected move-out date is approaching. Please contact the property team if your plans have changed.',
    );
  }

  private async sendMail(
    to: string,
    subject: string,
    text: string,
  ): Promise<void> {
    const host = process.env.SMTP_HOST;
    const from = process.env.SMTP_FROM;
    if (!host || !from) {
      throw new AppException(
        503,
        AppErrorCode.EMAIL_DELIVERY_UNAVAILABLE,
        'Email delivery is not configured',
      );
    }

    const port = Number(process.env.SMTP_PORT ?? 587);
    if (!Number.isInteger(port) || port < 1 || port > 65535) {
      throw new AppException(
        HttpStatus.SERVICE_UNAVAILABLE,
        AppErrorCode.EMAIL_DELIVERY_UNAVAILABLE,
        'Email delivery is not configured correctly',
      );
    }

    const transport = createTransport({
      host,
      port,
      secure: process.env.SMTP_SECURE === 'true',
      auth:
        process.env.SMTP_USER && process.env.SMTP_PASSWORD
          ? {
              user: process.env.SMTP_USER,
              pass: process.env.SMTP_PASSWORD,
            }
          : undefined,
    });

    try {
      await transport.sendMail({
        from,
        to,
        subject,
        text,
      });
    } catch (error) {
      this.logger.error(
        'Failed to send email',
        error instanceof Error ? error.stack : undefined,
      );
      throw new AppException(
        503,
        AppErrorCode.EMAIL_DELIVERY_UNAVAILABLE,
        'Could not deliver the email',
      );
    } finally {
      transport.close();
    }
  }
}
