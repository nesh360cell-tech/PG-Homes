import { Injectable } from "@nestjs/common";
import { createTransport } from "nodemailer";
import { classifySmtpError, describeSmtpError } from "./smtp-error";
import { resolvePublicSmtpHost } from "./smtp-host-guard";

export interface OrgSmtpSettings {
  host: string;
  port: number;
  secure: boolean;
  username?: string;
  password?: string;
  fromEmail: string;
  senderName: string;
}

export interface OrgMailMessage {
  to: string;
  subject: string;
  text: string;
  html?: string;
}

export class OrgMailDeliveryError extends Error {
  constructor(
    message: string,
    readonly failureCode: string,
    readonly temporary: boolean,
  ) {
    super(message);
  }
}

/**
 * Sends mail through an owner's own SMTP account. Platform mail (sign-in
 * codes, invitations) stays on EmailVerificationService.
 */
@Injectable()
export class OrgMailerService {
  async send(
    settings: OrgSmtpSettings,
    message: OrgMailMessage,
  ): Promise<{ messageId: string }> {
    const target = await resolvePublicSmtpHost(settings.host, {
      allowPrivate: process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP === "true",
    });
    const transport = createTransport({
      host: target.address,
      port: settings.port,
      secure: settings.secure,
      requireTLS: !settings.secure,
      tls: { servername: settings.host },
      auth:
        settings.username && settings.password
          ? { user: settings.username, pass: settings.password }
          : undefined,
      connectionTimeout: 10_000,
      greetingTimeout: 10_000,
      socketTimeout: 20_000,
    });
    try {
      const info = await transport.sendMail({
        from: { name: settings.senderName, address: settings.fromEmail },
        to: message.to,
        subject: message.subject,
        text: message.text,
        html: message.html,
      });
      return { messageId: String(info.messageId ?? "") };
    } catch (error) {
      const classification = classifySmtpError(error);
      throw new OrgMailDeliveryError(
        describeSmtpError(error),
        classification.code,
        classification.temporary,
      );
    } finally {
      transport.close();
    }
  }
}
