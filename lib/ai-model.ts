import { createOpenAI } from "@ai-sdk/openai";

export type ResolvedAiModel =
  | {
      ok: true;
      providerKey: string;
      modelId: string;
      baseURL: string;
      apiMode: "chat" | "responses";
      model: ReturnType<ReturnType<typeof createOpenAI>["chat"]>;
    }
  | {
      ok: false;
      errorMessage: string;
    };

type PresetDefaults = {
  prefix: string;
  defaultBaseURL?: string;
  defaultModel: string;
  defaultApiMode?: "chat" | "responses";
};

const PRESETS: Record<string, PresetDefaults> = {
  deepseek: {
    prefix: "DEEPSEEK",
    defaultBaseURL: "https://api.deepseek.com",
    defaultModel: "deepseek-chat",
    defaultApiMode: "chat",
  },
  xing: {
    prefix: "XING",
    defaultModel: "Xing4.1-Preview",
    defaultApiMode: "chat",
  },
};

function resolvePreset(rawSelector: string): {
  providerKey: string;
  prefix: string;
  defaultBaseURL?: string;
  defaultModel?: string;
  defaultApiMode: "chat" | "responses";
} {
  const normalized = rawSelector.trim().toLowerCase();
  if (!normalized || normalized.startsWith("deepseek")) {
    return {
      providerKey: "deepseek",
      ...PRESETS.deepseek,
      defaultApiMode: PRESETS.deepseek.defaultApiMode ?? "chat",
    };
  }
  if (normalized === "xing" || normalized.startsWith("xing4")) {
    return {
      providerKey: "xing",
      ...PRESETS.xing,
      defaultApiMode: PRESETS.xing.defaultApiMode ?? "chat",
    };
  }

  // 允许任意自定义厂商前缀（例如 AI_MODEL_PROVIDER=qwen -> QWEN_API_KEY / QWEN_BASE_URL / QWEN_MODEL）
  const prefix = normalized.replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "").toUpperCase();
  return {
    providerKey: normalized,
    prefix: prefix || "DEEPSEEK",
    defaultApiMode: "chat",
  };
}

/**
 * 根据 `.env.local` 中的 `AI_MODEL_PROVIDER`（默认 `deepseek`）解析当前激活的模型配置。
 * 支持同时在环境变量里保留多套模型密钥与地址，仅修改 `AI_MODEL_PROVIDER` 即可无缝切换。
 */
export function resolveAiModel(): ResolvedAiModel {
  const selector = process.env.AI_MODEL_PROVIDER?.trim() || "deepseek";
  const preset = resolvePreset(selector);
  const { prefix } = preset;

  const apiKey = process.env[`${prefix}_API_KEY`]?.trim();
  const baseURL = process.env[`${prefix}_BASE_URL`]?.trim() || preset.defaultBaseURL;
  const modelId = process.env[`${prefix}_MODEL`]?.trim() || preset.defaultModel;
  const rawMode = (process.env[`${prefix}_API_MODE`]?.trim() || preset.defaultApiMode).toLowerCase();
  const apiMode: "chat" | "responses" = rawMode === "responses" ? "responses" : "chat";

  if (!apiKey) {
    return {
      ok: false,
      errorMessage: `当前模型通道为 ${preset.providerKey}，未配置 ${prefix}_API_KEY。请在 .env.local 或 Vercel 环境变量中配置后重启。`,
    };
  }
  if (!baseURL) {
    return {
      ok: false,
      errorMessage: `当前模型通道为 ${preset.providerKey}，未配置 ${prefix}_BASE_URL。请在 .env.local 或 Vercel 环境变量中配置接口地址。`,
    };
  }
  if (!modelId) {
    return {
      ok: false,
      errorMessage: `当前模型通道为 ${preset.providerKey}，未配置 ${prefix}_MODEL。`,
    };
  }

  const provider = createOpenAI({
    apiKey,
    baseURL,
  });

  const model = apiMode === "responses" ? provider.responses(modelId) : provider.chat(modelId);

  return {
    ok: true,
    providerKey: preset.providerKey,
    modelId,
    baseURL,
    apiMode,
    model,
  };
}
