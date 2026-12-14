import { Injectable, OnModuleInit } from "@nestjs/common";
import { InjectQueue } from "@nestjs/bullmq";
import { Queue } from "bullmq";
import { COMMUNICATIONS_QUEUE } from "./communications.constants";

@Injectable()
export class CommunicationsScheduler implements OnModuleInit {
  constructor(
    @InjectQueue(COMMUNICATIONS_QUEUE)
    private readonly queue: Queue,
  ) {}

  async onModuleInit(): Promise<void> {
    await this.queue.add(
      "rent-reminder-scan",
      {},
      {
        jobId: "rent-reminder-scan",
        repeat: { pattern: "0 * * * *", tz: "Asia/Kolkata" },
        attempts: 5,
        backoff: { type: "exponential", delay: 30_000 },
        removeOnComplete: 200,
        removeOnFail: 200,
      },
    );
  }
}
