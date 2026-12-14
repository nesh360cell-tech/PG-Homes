import 'reflect-metadata';
import { Queue } from 'bullmq';
import { IntakeService } from './intake.service';
import { IntakeScheduler } from './intake.scheduler';

describe('IntakeScheduler', () => {
  it('removes stale repeatable polls when service-account credentials are absent', async () => {
    const queue = {
      getRepeatableJobs: jest.fn().mockResolvedValue([
        {
          name: 'poll-property-intake-sheets',
          key: 'stale-intake-poll',
        },
        { name: 'unrelated-job', key: 'keep-this-job' },
      ]),
      removeRepeatableByKey: jest.fn().mockResolvedValue(true),
      add: jest.fn(),
    };
    const intake = { isSheetPollingConfigured: () => false };
    const scheduler = new IntakeScheduler(
      queue as unknown as Queue,
      intake as IntakeService,
    );

    await scheduler.onModuleInit();

    expect(queue.removeRepeatableByKey).toHaveBeenCalledWith(
      'stale-intake-poll',
    );
    expect(queue.add).toHaveBeenCalledWith(
      'send-move-out-reminders',
      {},
      expect.objectContaining({
        repeat: { pattern: '0 */6 * * *' },
      }),
    );
  });

  it('registers a five-minute repeat when service-account credentials are configured', async () => {
    const queue = {
      getRepeatableJobs: jest.fn(),
      removeRepeatableByKey: jest.fn(),
      add: jest.fn().mockResolvedValue({}),
    };
    const intake = { isSheetPollingConfigured: () => true };
    const scheduler = new IntakeScheduler(
      queue as unknown as Queue,
      intake as IntakeService,
    );

    await scheduler.onModuleInit();

    expect(queue.add).toHaveBeenCalledWith(
      'poll-property-intake-sheets',
      {},
      expect.objectContaining({
        repeat: { pattern: '*/5 * * * *' },
        attempts: 3,
      }),
    );
  });
});
