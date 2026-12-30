# mcp.st

A pure-Smalltalk **Model Context Protocol (MCP)** server and client toolkit for Pharo (Pharo 12–15, native and WebAssembly, tailored for **Pharo Batteries** with zero external Metacello dependencies and zero VM coupling).

- **Dual Protocol Era Support**: seamlessly serves and consumes both **stateless MCP `2026-07-28`** (`server/discover` with `supportedVersions` & `_meta["io.modelcontextprotocol/serverInfo"]`, `_meta["io.modelcontextprotocol/protocolVersion"]` + `clientCapabilities`, `MCP-Protocol-Version` / `Mcp-Method` / `=?base64?...?=` `Mcp-Name` HTTP headers, `resultType`, `ttlMs` & `cacheScope`) and **stateful MCP `2025-03-26`..`2025-11-25`** (`initialize`, `notifications/initialized`, `Mcp-Session-Id` lifecycle + `DELETE`, `ping`, per-item isolated JSON-RPC batches).
- **Non-Blocking Native & WebAssembly Transports with Cancellation Safety**:
  - **Streamable HTTP**: unmanaged `ZnMultiThreadedServer` bound strictly to `127.0.0.1` (`Host` & `Origin` DNS-rebinding guards, `/dev/urandom` Bearer token auth for `#development`/`#full`, immediate-flush `MCPSseStreamingEntity` SSE), `MCPStreamableHttpClientTransport` (`ZnClient` natively, `WebFetch` on WebAssembly), and `(clientScope, requestId)`-scoped `notifications/cancelled` + `ifCurtailed:` worker termination.
  - **Stdio & Subprocess (Native POSIX)**: dedicated per-descriptor `TFWorker` OS threads + C-heap `ExternalAddress` POSIX `read(2)` and `write(2)` + `FD_CLOEXEC` `posix_spawnp(3)` (`MCPSubprocessClientTransport` with `ifCurtailed:` teardown, automatic respawn/re-handshake, and `isSupportedOnCurrentPlatform` symbol probing so WebAssembly/non-POSIX runtimes fail fast cleanly), `dup(1)` + `dup2(2, 1)` stdout-isolated headless server (`MCPStdioServerTransport`), and dynamic `LibUVLoop` pipe client (`MCPLibUVPipeTransport`).
  - **Browser WebAssembly (`pharo.wasm` / `pharo-web.wasm`)**: full in-image `MCPPharoServer` tool execution over zero-socket `MCPLoopbackTransport`, outbound CORS HTTPS `MCPClient` calls over `MCPStreamableHttpClientTransport` (`WebFetchPlugin` / browser `fetch()`), and Wasm SIMD128 `SimdJSONPlugin` framing.
- **Live Pharo Image Toolset (`MCPPharoServer`)**: 11 annotated (`readOnlyHint`, `destructiveHint`, `privacySensitiveHint`) and strict-schema (`additionalProperties: false`) built-in tools gated by `#readOnly` (default: `pharo_search` via `fzf.st`, `pharo_get_class`, `pharo_get_method`, `pharo_list_packages`, `pharo_references`, `pharo://` resources), `#development` (authenticated: `pharo_run_tests`, `pharo_compile_method`, layout/slot/trait-preserving `pharo_define_class`, `pharo_screenshot` with `'world' | 'activeWindow'` target), and `#full` (authenticated: `pharo_eval`, `pharo_inspect`), plus Spec2 `MCPWorkbenchPresenter` and zero-socket `MCPLoopbackTransport` integration with [**`ai.st`**](https://github.com/massimo-nocentini/ai.st) (`GeminiChatSession` & `AIChatPresenter`).

![Pharo MCP Server Workbench & Live JSON-RPC 2.0 Traffic](docs/images/mcp-workbench-live.png)

## Installation

```smalltalk
Metacello new
	baseline: 'MCP';
	repository: 'github://massimo-nocentini/mcp.st:master/src';
	load.
```

For headless / server / WebAssembly environments (zero UI dependencies): `load: 'headless'`.

## Quickstart

### 1. Expose a Live Pharo Image over Streamable HTTP (`127.0.0.1`)
```smalltalk
http := MCPPharoServer startReadOnlyOnPort: 8099.
http clientConfigJson.

"Or enable SUnit test execution & method compilation (auto-generates Bearer token):"
devHttp := MCPPharoServer startDevelopmentOnPort: 8099.
devHttp clientConfigJson.
```

### 2. Headless `stdio` Server
```sh
pharo --headless Pharo15-batteries.image eval "MCPPharoServer startStdio"
```

### 3. Call External MCP Servers from Smalltalk (`MCPClient`)
```smalltalk
client := MCPClient on: (MCPSubprocessClientTransport
	command: 'npx'
	arguments: #( '-y' '@modelcontextprotocol/server-filesystem' '/tmp' )).
[
	client useLegacy2025; connect.
	client listTools.
] ensure: [ client close ].
```

### 4. In-Image Gemini Live Agent Loop (with [`ai.st`](https://github.com/massimo-nocentini/ai.st))
```smalltalk
AIChatPresenter open.   "World Menu -> Tools -> Gemini Live Image Chat"
```

## License

MIT — see [LICENSE](LICENSE).
