import { createHmac, timingSafeEqual } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';

interface RazorpayOrderResponse {
  id: string;
  amount: number;
  currency: string;
  status: string;
}

interface RazorpayRefundResponse {
  id: string;
  payment_id: string;
  amount: number;
  currency: string;
  status: string;
}

@Injectable()
export class RazorpayAdapter {
  get publicKeyId(): string {
    return this.requiredEnv('RAZORPAY_KEY_ID');
  }

  async createOrder(
    amountPaise: bigint,
    receipt: string,
  ): Promise<RazorpayOrderResponse> {
    return this.request<RazorpayOrderResponse>('/orders', {
      amount: Number(amountPaise),
      currency: 'INR',
      receipt,
      payment_capture: 1,
    });
  }

  async createRefund(
    paymentId: string,
    amountPaise: bigint,
    receipt: string,
  ): Promise<RazorpayRefundResponse> {
    return this.request<RazorpayRefundResponse>(
      `/payments/${encodeURIComponent(paymentId)}/refund`,
      {
        amount: Number(amountPaise),
        receipt,
      },
    );
  }

  verifyWebhookSignature(rawBody: Buffer, signature: string | undefined): boolean {
    const secret = process.env.RAZORPAY_WEBHOOK_SECRET;
    if (!secret || !signature || !/^[a-f\d]{64}$/i.test(signature)) return false;
    const expected = createHmac('sha256', secret).update(rawBody).digest();
    const supplied = Buffer.from(signature, 'hex');
    return supplied.length === expected.length && timingSafeEqual(supplied, expected);
  }

  private async request<T>(path: string, payload: Record<string, unknown>): Promise<T> {
    const keyId = this.requiredEnv('RAZORPAY_KEY_ID');
    const keySecret = this.requiredEnv('RAZORPAY_KEY_SECRET');
    let response: Response;
    try {
      response = await fetch(`https://api.razorpay.com/v1${path}`, {
        method: 'POST',
        headers: {
          Authorization: `Basic ${Buffer.from(`${keyId}:${keySecret}`).toString('base64')}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(10_000),
      });
    } catch {
      throw new AppException(
        503,
        AppErrorCode.PAYMENT_PROVIDER_UNAVAILABLE,
        'Payment provider is temporarily unavailable',
      );
    }

    const responseText = await response.text();
    let parsed: unknown;
    try {
      parsed = JSON.parse(responseText);
    } catch {
      throw new AppException(
        502,
        AppErrorCode.PAYMENT_PROVIDER_UNAVAILABLE,
        'Payment provider returned an invalid response',
      );
    }
    if (!response.ok || typeof parsed !== 'object' || parsed === null) {
      throw new AppException(
        502,
        AppErrorCode.PAYMENT_PROVIDER_UNAVAILABLE,
        'Payment provider could not complete the request',
      );
    }
    return parsed as T;
  }

  private requiredEnv(name: string): string {
    const value = process.env[name];
    if (!value) {
      throw new AppException(
        503,
        AppErrorCode.PAYMENT_PROVIDER_UNAVAILABLE,
        'Payment provider is not configured',
      );
    }
    return value;
  }
}
