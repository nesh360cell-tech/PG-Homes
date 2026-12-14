import { Injectable, Logger, OnModuleInit } from '@nestjs/common';
import {
  InjectQueue,
  OnWorkerEvent,
  Processor,
  WorkerHost,
} from '@nestjs/bullmq';
import { Job, Queue } from 'bullmq';
import { EmailVerificationService } from '../auth/email-verification.service';
import { PrismaService } from '../prisma/prisma.service';
import {
  INTAKE_NOTIFICATION_QUEUE,
  SHEET_INTAKE_QUEUE,
} from './intake.constants';
import { IntakeService } from './intake.service';

const POLL_SHEETS_JOB = 'poll-property-intake-sheets';
const MOVE_OUT_REMINDER_JOB = 'send-move-out-reminders';

@Processor(SHEET_INTAKE_QUEUE, { concurrency: 1 })
export class IntakeProcessor extends WorkerHost {
  private readonly logger = new Logger(IntakeProcessor.name);

  constructor(private readonly intake: IntakeService) {
    super();
  }

  async process(job: Job): Promise<number> {
    if (job.name === MOVE_OUT_REMINDER_JOB) {
      const queued = await this.intake.sendMoveOutReminders();
      this.logger.log(`Queued ${queued} move-out reminder(s)`);
      return queued;
    }
    if (job.name !== POLL_SHEETS_JOB) {
      throw new Error(`Unsupported intake job: ${job.name}`);
    }
    const imported = await this.intake.pollConfiguredProperties();
    this.logger.log(
      `Google Sheets intake poll completed; imported ${imported} new request(s)`,
    );
    return imported;
  }

  @OnWorkerEvent('failed')
  onFailed(job: Job | undefined, error: Error): void {
    this.logger.error(
      `Google Sheets intake job ${job?.id ?? 'unknown'} failed: ${error.message}`,
    );
  }
}

@Processor(INTAKE_NOTIFICATION_QUEUE, { concurrency: 2 })
export class IntakeNotificationProcessor extends WorkerHost {
  private readonly logger = new Logger(IntakeNotificationProcessor.name);

  constructor(
    private readonly email: EmailVerificationService,
    private readonly prisma: PrismaService,
  ) {
    super();
  }

  async process(job: Job): Promise<void> {
    const { to, reason, allocationId, recipients } = job.data as {
      to?: string;
      reason?: string;
      allocationId?: string;
      recipients?: string[];
    };
    if (
      job.name === 'move.out.reminder' &&
      allocationId &&
      recipients?.length
    ) {
      for (const recipient of recipients) {
        await this.email.sendMoveOutReminder(recipient);
      }
      await this.prisma.allocation.updateMany({
        where: {
          id: allocationId,
          moveOutReminderSentAt: null,
        },
        data: { moveOutReminderSentAt: new Date() },
      });
      return;
    }
    if (!to) throw new Error('Notification recipient is missing');
    if (job.name === 'intake.created') {
      await this.email.sendIntakeCreated(to);
      return;
    }
    if (job.name === 'intake.approved') {
      await this.email.sendIntakeApproved(to);
      return;
    }
    if (job.name === 'intake.rejected' && reason) {
      await this.email.sendIntakeRejected(to, reason);
      return;
    }
    throw new Error(`Unsupported intake notification job: ${job.name}`);
  }

  @OnWorkerEvent('failed')
  onFailed(job: Job | undefined, error: Error): void {
    this.logger.error(
      `Intake notification job ${job?.id ?? 'unknown'} failed: ${error.message}`,
    );
  }
}

@Injectable()
export class IntakeScheduler implements OnModuleInit {
  private readonly logger = new Logger(IntakeScheduler.name);

  constructor(
    @InjectQueue(SHEET_INTAKE_QUEUE)
    private readonly queue: Queue,
    private readonly intake: IntakeService,
  ) {}

  async onModuleInit(): Promise<void> {
    await this.queue.add(
      MOVE_OUT_REMINDER_JOB,
      {},
      {
        jobId: MOVE_OUT_REMINDER_JOB,
        repeat: { pattern: '0 */6 * * *' },
        attempts: 3,
        backoff: { type: 'exponential', delay: 30_000 },
        removeOnComplete: 100,
        removeOnFail: 100,
      },
    );
    if (!this.intake.isSheetPollingConfigured()) {
      this.logger.warn(
        'Google Sheets intake polling is disabled; configure the service-account environment variables to enable it',
      );
      const existingJobs = await this.queue.getRepeatableJobs();
      for (const job of existingJobs) {
        if (job.name === POLL_SHEETS_JOB) {
          await this.queue.removeRepeatableByKey(job.key);
          this.logger.warn('Removed stale Google Sheets intake repeat job');
        }
      }
      return;
    }
    await this.queue.add(
      POLL_SHEETS_JOB,
      {},
      {
        jobId: POLL_SHEETS_JOB,
        repeat: { pattern: '*/5 * * * *' },
        attempts: 3,
        backoff: { type: 'exponential', delay: 30_000 },
        removeOnComplete: 100,
        removeOnFail: 100,
      },
    );
  }
}
