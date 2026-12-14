import { Injectable } from "@nestjs/common";
import {
  WhatsAppTemplateSpec,
  buildTemplatePayload,
} from "../domain/whatsapp-templates";

export interface WhatsAppCloudSettings {
  wabaId: string;
  phoneNumberId: string;
  apiVersion: string;
  accessToken: string;
}

export interface WhatsAppPhoneInfo {
  display_phone_number?: string;
  verified_name?: string;
  quality_rating?: string;
  code_verification_status?: string;
}

export interface WhatsAppTemplateRecord {
  id?: string;
  name?: string;
  language?: string;
  status?: string;
  category?: string;
  rejected_reason?: string;
}

export class WhatsAppCloudError extends Error {
  constructor(
    message: string,
    readonly failureCode: string,
    readonly temporary: boolean,
    readonly httpStatus?: number,
  ) {
    super(message);
    this.name = "WhatsAppCloudError";
  }
}

interface GraphErrorBody {
  error?: {
    message?: string;
    code?: number | string;
    error_subcode?: number | string;
    error_user_title?: string;
    error_user_msg?: string;
  };
}

@Injectable()
export class WhatsAppCloudClient {
  async getPhoneNumber(
    settings: WhatsAppCloudSettings,
  ): Promise<WhatsAppPhoneInfo> {
    const query = new URLSearchParams({
      fields:
        "display_phone_number,verified_name,quality_rating,code_verification_status",
    });
    return this.request<WhatsAppPhoneInfo>(
      settings,
      `${encodeURIComponent(settings.phoneNumberId)}?${query}`,
      { method: "GET" },
    );
  }

  async submitTemplate(
    settings: WhatsAppCloudSettings,
    spec: WhatsAppTemplateSpec,
  ): Promise<{ id?: string }> {
    return this.request<{ id?: string }>(
      settings,
      `${encodeURIComponent(settings.wabaId)}/message_templates`,
      {
        method: "POST",
        body: JSON.stringify({
          name: spec.name,
          language: spec.language,
          category: spec.category,
          components: [
            {
              type: "BODY",
              text: spec.body,
              example: { body_text: [[...spec.examples]] },
            },
          ],
        }),
      },
    );
  }

  async getTemplates(
    settings: WhatsAppCloudSettings,
    name: string,
  ): Promise<WhatsAppTemplateRecord[]> {
    const query = new URLSearchParams({
      name,
      fields: "id,name,language,status,category,rejected_reason",
    });
    const result = await this.request<{ data?: WhatsAppTemplateRecord[] }>(
      settings,
      `${encodeURIComponent(settings.wabaId)}/message_templates?${query}`,
      { method: "GET" },
    );
    return Array.isArray(result.data) ? result.data : [];
  }

  async sendTemplate(
    settings: WhatsAppCloudSettings,
    toE164: string,
    spec: Pick<WhatsAppTemplateSpec, "name" | "language">,
    params: readonly string[],
  ): Promise<{ messageId: string }> {
    const result = await this.request<{
      messages?: Array<{ id?: string }>;
    }>(
      settings,
      `${encodeURIComponent(settings.phoneNumberId)}/messages`,
      {
        method: "POST",
        body: JSON.stringify(buildTemplatePayload(toE164, spec, params)),
      },
    );
    const messageId = result.messages?.[0]?.id;
    if (!messageId) {
      throw new WhatsAppCloudError(
        "Meta did not return a WhatsApp message ID.",
        "MISSING_MESSAGE_ID",
        true,
      );
    }
    return { messageId };
  }

  isAlreadyExists(error: unknown): boolean {
    return (
      error instanceof WhatsAppCloudError &&
      error.failureCode === "100" &&
      error.message.toLowerCase().includes("already exists")
    );
  }

  private async request<T>(
    settings: WhatsAppCloudSettings,
    path: string,
    init: Pick<RequestInit, "method" | "body">,
  ): Promise<T> {
    let response: Response;
    try {
      response = await fetch(
        `https://graph.facebook.com/${settings.apiVersion}/${path}`,
        {
          ...init,
          headers: {
            Authorization: `Bearer ${settings.accessToken}`,
            "Content-Type": "application/json",
          },
          signal: AbortSignal.timeout(10_000),
        },
      );
    } catch {
      throw new WhatsAppCloudError(
        "Meta WhatsApp Cloud API is temporarily unavailable.",
        "META_NETWORK",
        true,
      );
    }

    let body: unknown;
    try {
      body = await response.json();
    } catch {
      throw new WhatsAppCloudError(
        "Meta returned an invalid WhatsApp Cloud API response.",
        "META_INVALID_RESPONSE",
        response.status >= 500,
        response.status,
      );
    }
    if (!response.ok) {
      const graphError =
        typeof body === "object" && body !== null
          ? (body as GraphErrorBody).error
          : undefined;
      const code = String(graphError?.code ?? response.status);
      const originalMessage = graphError?.message ?? "";
      const mapped = this.mapError(code, response.status, originalMessage);
      throw new WhatsAppCloudError(
        mapped.message,
        code,
        mapped.temporary,
        response.status,
      );
    }
    return body as T;
  }

  private mapError(
    code: string,
    httpStatus: number,
    originalMessage: string,
  ): { message: string; temporary: boolean } {
    if (code === "190") {
      return {
        message: "The WhatsApp access token is invalid or expired.",
        temporary: false,
      };
    }
    if (code === "100") {
      return {
        message: originalMessage.toLowerCase().includes("already exists")
          ? "This WhatsApp template already exists in the business account."
          : "Meta could not find the supplied WhatsApp business or phone number ID.",
        temporary: false,
      };
    }
    if (["4", "80007", "131016"].includes(code) || httpStatus === 429) {
      return {
        message: "Meta rate-limited the WhatsApp request. Try again shortly.",
        temporary: true,
      };
    }
    if (code === "131026") {
      return {
        message: "The recipient cannot receive WhatsApp messages.",
        temporary: false,
      };
    }
    if (code === "131047") {
      return {
        message:
          "The WhatsApp customer care window is closed; use an approved template.",
        temporary: false,
      };
    }
    if (code === "132001") {
      return {
        message: "The WhatsApp template is missing or not approved.",
        temporary: false,
      };
    }
    if (/^1320\d+$/.test(code)) {
      return {
        message:
          "WhatsApp template parameters do not match the approved template.",
        temporary: false,
      };
    }
    if (httpStatus >= 500 || httpStatus === 408) {
      return {
        message: "Meta WhatsApp Cloud API is temporarily unavailable.",
        temporary: true,
      };
    }
    return {
      message: "Meta rejected the WhatsApp Cloud API request.",
      temporary: false,
    };
  }
}
