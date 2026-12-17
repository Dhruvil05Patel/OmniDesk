---
name: local-ai-ollama-whisperkit
description: Guides 100% local macOS AI orchestration via Ollama/LM Studio OpenAI-compatible endpoints and on-device Argmax WhisperKit Core ML speech recognition without leaking data off-device.
---

# Local AI Mode (`Ollama` + `WhisperKit`) Skill

Provides implementation patterns for zero-cloud execution in OmniDesk:

## 1. Local LLM Inference (`Ollama` & `LM Studio`)
- **Ollama Endpoints**:
  - Model Discovery: `GET http://localhost:11434/api/tags` returning `{ "models": [ { "name": "...", "size": 123, "details": { "parameter_size": "7B", "quantization_level": "Q4_K_M" } } ] }`.
  - Chat + Tool Calling: `POST http://localhost:11434/v1/chat/completions` (OpenAI-compatible `messages` + `tools` schema).
  - On-Demand Pull: `POST http://localhost:11434/api/pull` with `{ "name": "<model>", "stream": false }` (bounded timeout).
- **LM Studio Endpoints**:
  - Discovery: `GET http://localhost:1234/v1/models`.
  - Chat + Tool Calling: `POST http://localhost:1234/v1/chat/completions`.
- **Small Local Model Tool-Call Fallback**:
  - Quantized 3B–8B local models sometimes emit JSON text (`{"tool_calls":[{"name":...,"arguments":...}]}` or `<tool_call>...</tool_call>`) instead of native OpenAI `message.tool_calls`. Parse structured JSON tool envelopes cleanly when native `tool_calls` is empty.
- **Offline Lock Guarantee**:
  - When `offlineLocalOnlyMode == true`, **never** silently fall back to Groq, OpenAI, Anthropic, or Gemini. Fail fast with an actionable `AgentTransportError.offlineLocalServerUnavailable(...)`.

## 2. WhisperKit SPM & Core ML Weight Lifecycle
- Integrate `https://github.com/argmaxinc/WhisperKit.git` (`from: "1.1.0"`) via Swift Package Manager on the `OmniDesk` target.
- Never commit Core ML `.mlmodelc` weights into Git. Store downloaded weights on-demand in `~/Library/Application Support/OmniDesk/Models/WhisperKit/`.
- Model mapping:
  - `.tiny` -> `"openai_whisper-tiny"`
  - `.base` -> `"openai_whisper-base"`
  - `.small` -> `"openai_whisper-small"`
- Download & compile via `WhisperKit.download(variant:downloadBase:progressCallback:)` and load/prewarm `WhisperKitConfig(model:modelFolder:download:false)` on Apple Neural Engine (`ANE`) off the main thread.
- Keep `MockWhisperTranscriptStore` + injected inference closure support so unit tests run fast and offline without network downloads.
