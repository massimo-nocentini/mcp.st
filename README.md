# mcp.st

A pure-Smalltalk **Model Context Protocol (MCP)** server and client toolkit for Pharo (Pharo 12–15, native and WebAssembly, tailored for **Pharo Batteries** with zero external Metacello dependencies and zero VM coupling).

- **Dual Protocol Era Support**: seamlessly serves and consumes both **stateless MCP `2026-07-28`** (`server/discover` with `supportedVersions` & `_meta["io.modelcontextprotocol/serverInfo"]`, `_meta["io.modelcontextprotocol/protocolVersion"]` + `clientCapabilities`, `MCP-Protocol-Version` / `Mcp-Method` / `=?base64?...?=` `Mcp-Name` HTTP headers, `resultType`, `ttlMs` & `cacheScope`) and **stateful MCP `2025-03-26`..`2025-11-25`** (`initialize`, `notifications/initialized`, `Mcp-Session-Id` lifecycle + `DELETE`, `ping`, per-item isolated JSON-RPC batches).
- **Non-Blocking Native & WebAssembly Transports**:
  - **Streamable HTTP**: unmanaged `ZnMultiThreadedServer` bound strictly to `127.0.0.1` (`Host` & `Origin` DNS-rebinding guards, `/dev/urandom` Bearer token auth for `#development`/`#full`, immediate-flush `MCPSseStreamingEntity` SSE) and `MCPStreamableHttpClientTransport` (`ZnClient` natively, `WebFetch` on WebAssembly).
  - **Stdio & Subprocess**: dedicated per-descriptor `TFWorker` OS threads + C-heap `ExternalAddress` POSIX `read(2)` and `write(2)` + `FD_CLOEXEC` `posix_spawnp(3)` (`MCPSubprocessClientTransport`, never freezing the VM scheduler), `dup(1)` + `dup2(2, 1)` stdout-isolated headless server (`MCPStdioServerTransport`), and dynamic `LibUVLoop` pipe client (`MCPLibUVPipeTransport`).
- **Live Pharo Image Toolset (`MCPPharoServer`)**: capability-gated `#readOnly` (default: `pharo_search` via `fzf.st`, `pharo_get_class`, `pharo_get_method`, `pharo_list_packages`, `pharo_references`, `pharo://` resources), `#development` (authenticated: `pharo_run_tests`, `pharo_compile_method`, layout/slot/trait-preserving `pharo_define_class`, `pharo_screenshot`), and `#full` (authenticated: `pharo_eval`, `pharo_inspect`), plus Spec2 `MCPWorkbenchPresenter`.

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

## License

MIT — see [LICENSE](LICENSE).
