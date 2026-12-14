import { Injectable, OnModuleInit } from '@nestjs/common';
import { InjectQueue, Processor, WorkerHost } from '@nestjs/bullmq';
import { Job, Queue } from 'bullmq';
import { BillingService } from './billing.service';

export const RENT_INVOICE_QUEUE = 'rent-invoices';
const DAILY_CATCHUP_JOB = 'daily-rent-invoice-catchup';

@Processor(RENT_INVOICE_QUEUE, { concurrency: 1 })
export class RentInvoiceProcessor extends WorkerHost {
  constructor(private readonly billing: BillingService) {
    super();
  }

  async process(job: Job): Promise<number> {
    if (job.name !== DAILY_CATCHUP_JOB) {
      throw new Error(`Unsupported rent invoice job: ${job.name}`);
    }
    return this.billing.runRentCatchup();
  }
}

@Injectable()
export class BillingScheduler implements OnModuleInit {
  constructor(
    @InjectQueue(RENT_INVOICE_QUEUE)
    private readonly queue: Queue,
  ) {}

  async onModuleInit(): Promise<void> {
    await this.queue.add(
      DAILY_CATCHUP_JOB,
      {},
      {
        jobId: DAILY_CATCHUP_JOB,
        repeat: { pattern: '0 2 * * *' },
        removeOnComplete: true,
      },
    );
  }
}
