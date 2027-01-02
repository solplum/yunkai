// 数据类型与枚举：全 app 共用的最小类型集合
export interface ChatMsg {
  role: string;
  content: string;
  tool_calls?: ToolCall[];   // assistant 发起工具调用时携带
  tool_call_id?: string;     // role=tool 回传结果时对应调用 id
  content_parts?: ContentPart[];  // 多模态：非空时请求体 content 输出数组（内部字段，序列化前转 wire）
}

// 多模态 content 数组元素：type=text 带 text；type=image_url 带 image_url.url（data:base64）
export interface ContentPart {
  type: string;
  text?: string;
  image_url?: ContentImage;
}

export interface ContentImage {
  url: string;
}

// 出网消息：content 允许字符串或数组（与 ChatMsg 分开，ArkTS 静态类型不做隐式联合推断）
export interface WireMessage {
  role: string;
  content: string | ContentPart[];
  tool_calls?: ToolCall[];
  tool_call_id?: string;
}

// OpenAI 兼容 function calling 协议
export interface FunctionCall {
  name: string;
  arguments: string; // JSON 字符串
}
export interface ToolCall {
  id: string;
  type: string; // 'function'
  function: FunctionCall;
  thought_signature?: string; // Gemini 2.5/3 tool-call round-trip signature (stripped for OpenAI wire)
}
// 工具定义（请求体 tools[] 元素）：OpenAI function calling 协议（type + function 描述）
export interface JsonSchema {
  type: string;
  properties?: Record<string, object>;
  required?: string[];
}
export interface FunctionDef {
  name: string;
  description: string;
  parameters?: JsonSchema;
}
export interface ToolDef {
  type: string;
  function?: FunctionDef;
}

export interface SearchHit { title: string; url: string; snippet: string }

export class Conv {
  id: number = 0;
  title: string = '';
  updatedAt: number = 0;
}

export class Msg {
  id: number = 0;
  convId: number = 0;
  role: string = '';
  content: string = '';   // user=问题原文; assistant=HTML 原文
  plain: string = '';     // assistant 剥标签纯文本
  turnNo: number = 0;     // assistant 从 1 递增
  createdAt: number = 0;
}

export class AppConfig {
  baseUrl: string = '';
  apiKey: string = '';
  apiProtocol: string = 'auto';       // auto | openai | anthropic | gemini
  model: string = '';
  visionModel: string = '';           // VISION 角色模型（留空回退 model）
  lightModel: string = '';            // LIGHT 角色模型（摘要/蒸馏，留空回退 model）
  longModel: string = 'glm-4.7';      // LONG 角色 / use_skill 长文生成模型
  autoRoute: boolean = true;          // 技能自动路由；false=仅 @名字 手动触发技能
  searchMode: string = 'auto';        // 保留字段（auto|builtin|external）
  searchProvider: string = 'bing';    // bing(免key爬取) | deepseek
  searchApiKey: string = '';
  apiKeyDecryptFailed: boolean = false;
  searchKeyDecryptFailed: boolean = false;
  memoryGear: string = 'free';        // 忆枢隐私挡位（strict|standard|free，默认 free 避免偏好误脱敏）
  maxSteps: number = 50;              // 任务步数档位（10/25/50/100，默认 50 支持长链路探索）
  imeSecurityMode: string = 'FULL';   // 云开输入法安全模式（BASIC|FULL，默认 FULL 放开自主输入）
  hdcDirectEndpoint: string = '';     // 本机无线调试直连端点（端口或 loopback/LAN host:port）
  relayUrl: string = '';              // Companion HDC Relay 地址（如 http://127.0.0.1:18765）
  relayToken: string = '';            // Companion HDC Relay Bearer 密钥（HUKS 密文落盘）
  relayTokenDecryptFailed: boolean = false;
  screenBlacklistRaw: string = '';    // 用户自定义敏感应用包名黑名单（逗号分隔）
}

// Agent 技能配方：skills 表一行（内置 eli5 与用户自建/蒸馏技能共用）
export class AgentSkill {
  id: number = 0;
  name: string = '';
  description: string = '';
  content: string = '';
  builtin: boolean = false;
  status: string = 'active';          // active | pending | archived
  source: string = 'manual';          // builtin | manual | imported | distilled
  targetBundle: string = '';
  replaySpecJson: string = '';
}

export enum NetMode { BUILTIN, EXTERNAL, NONE }
