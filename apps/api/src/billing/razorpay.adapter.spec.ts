import { createHmac } from 'node:crypto';
import { RazorpayAdapter } from './razorpay.adapter';

describe('RazorpayAdapter', () => {
  const originalSecret = process.env.RAZORPAY_WEBHOOK_SECRET;

  afterEach(() => {
    if (originalSecret === undefined) {
      delete process.env.RAZORPAY_WEBHOOK_SECRET;
    } else {
      process.env.RAZORPAY_WEBHOOK_SECRET = originalSecret;
    }
  });

  it('verifies the signature against the exact raw webhook bytes', () => {
    const adapter = new RazorpayAdapter();
    const rawBody = Buffer.from('{"event":"payment.captured"}');
    process.env.RAZORPAY_WEBHOOK_SECRET = 'test-webhook-secret';
    const signature = createHmac(
      'sha256',
      process.env.RAZORPAY_WEBHOOK_SECRET,
    )
      .update(rawBody)
      .digest('hex');

    expect(adapter.verifyWebhookSignature(rawBody, signature)).toBe(true);
    expect(
      adapter.verifyWebhookSignature(Buffer.from(`${rawBody.toString()} `), signature),
    ).toBe(false);
    expect(adapter.verifyWebhookSignature(rawBody, 'invalid')).toBe(false);
  });
});
