"
I load `mcp.st`, a pure-Smalltalk Model Context Protocol (MCP) server and client toolkit for Pharo (Pharo 12 to 15, native and WebAssembly) with zero external Metacello dependencies and zero VM coupling:

- `MCP-Core`: strict RFC 8259 JSON codec (`SimdJSON` on Batteries, `MCPStrictJsonReader` on stock Pharo), JSON-RPC 2.0 wire model, `MCPTool` / `MCPResource` / `MCPResourceTemplate` / `MCPPrompt`, and `MCPLoopbackTransport`;
- `MCP-Server`: dual-revision MCP server supporting both stateful `2025-03-26`..`2025-11-25` (`initialize`, `Mcp-Session-Id`) and stateless `2026-07-28` (`server/discover`, `_meta`, `MCP-Protocol-Version`, `Mcp-Method`, `Mcp-Name`, `resultType`, `ttlMs`/`cacheScope`), capability profiles (`#readOnly`, `#development`, `#full`), Bearer token auth, and watchdog-bounded worker processes;
- `MCP-Client`: dual-revision `2025-11-25` and `2026-07-28` MCP client;
- `MCP-Transport-HTTP`: unmanaged `ZnMultiThreadedServer` on `127.0.0.1` (`Host`/`Origin` DNS-rebinding guards + `MCPSseStreamingEntity`) and `MCPStreamableHttpClientTransport` (`ZnClient` natively, `WebFetch` on WebAssembly);
- `MCP-Transport-Stdio`: non-blocking `TFWorker` + `ExternalAddress` POSIX `read(2)` / `posix_spawnp(3)` subprocess client transport, `dup(1)`/`dup2(2, 1)` stdout-safe headless stdio server transport, and dynamic `LibUVLoop` pipe transport;
- `MCP-Pharo-Tools`: live Pharo image toolset (`pharo_search`, `pharo_get_class`, `pharo_get_method`, `pharo_list_packages`, `pharo_references`, `pharo_screenshot`, `pharo_run_tests`, `pharo_compile_method`, `pharo_define_class`, `pharo_eval`, `pharo_inspect`) and `pharo://` resources;
- `MCP-UI`: Spec2 `MCPWorkbenchPresenter` and Inspector views;
- `MCP-Tests`: offline + localhost HTTP + POSIX subprocess SUnit test suites.
"
Class {
	#name : 'BaselineOfMCP',
	#superclass : 'BaselineOf',
	#category : 'BaselineOfMCP',
	#package : 'BaselineOfMCP'
}

{ #category : 'baselines' }
BaselineOfMCP >> baseline: spec [

	<baseline>
	spec for: #common do: [
		spec
			package: 'MCP-Core';
			package: 'MCP-Server' with: [ spec requires: #( 'MCP-Core' ) ];
			package: 'MCP-Client' with: [ spec requires: #( 'MCP-Core' ) ];
			package: 'MCP-Transport-HTTP'
			with: [ spec requires: #( 'MCP-Core' 'MCP-Server' 'MCP-Client' ) ];
			package: 'MCP-Transport-Stdio'
			with: [ spec requires: #( 'MCP-Core' 'MCP-Server' 'MCP-Client' ) ];
			package: 'MCP-Pharo-Tools'
			with: [
				spec requires:
						#( 'MCP-Server' 'MCP-Transport-HTTP' 'MCP-Transport-Stdio' ) ];
			package: 'MCP-UI'
			with: [ spec requires: #( 'MCP-Server' 'MCP-Pharo-Tools' ) ];
			package: 'MCP-Tests'
			with: [
				spec requires:
						#( 'MCP-Core' 'MCP-Server' 'MCP-Client' 'MCP-Transport-HTTP'
						   'MCP-Transport-Stdio' 'MCP-Pharo-Tools' ) ].

		spec
			group: 'Core' with: #( 'MCP-Core' );
			group: 'Server' with: #( 'MCP-Core' 'MCP-Server' );
			group: 'Client' with: #( 'MCP-Core' 'MCP-Client' );
			group: 'HTTP' with: #( 'Server' 'Client' 'MCP-Transport-HTTP' );
			group: 'Stdio' with: #( 'Server' 'Client' 'MCP-Transport-Stdio' );
			group: 'Pharo-Tools' with: #( 'HTTP' 'Stdio' 'MCP-Pharo-Tools' );
			group: 'UI' with: #( 'Pharo-Tools' 'MCP-UI' );
			group: 'Tests' with: #( 'MCP-Tests' );
			group: 'headless' with: #( 'Pharo-Tools' 'Tests' );
			group: 'default' with: #( 'UI' 'Tests' ) ]
]
