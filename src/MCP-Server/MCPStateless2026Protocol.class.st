"
I implement the stateless Model Context Protocol `2026-07-28` specification:
- No `initialize` handshake or `Mcp-Session-Id`; every request carries `params._meta['io.modelcontextprotocol/protocolVersion']` and `params._meta['io.modelcontextprotocol/clientCapabilities']`.
- Over Streamable HTTP, enforces `MCP-Protocol-Version`, `Mcp-Method`, and `Mcp-Name` (on `tools/call`, `resources/read`, and `prompts/get`, decoding `=?base64?...?=` non-ASCII header values), returning HTTP 400 with `-32020` on mismatch, `-32021` on missing client capability, `-32022` (with `data.requested` and `data.supported`) on unsupported protocol version, `-32602` on missing `_meta`, and HTTP 404 with `-32601` on unknown methods or unadvertised server features.
- Implements `server/discover` (returning `supportedVersions` and `_meta['io.modelcontextprotocol/serverInfo']`), stamping `resultType: 'complete'` on every result and `ttlMs`/`cacheScope` on discover, list, and read results.
"
Class {
	#name : 'MCPStateless2026Protocol',
	#superclass : 'Object',
	#instVars : [
		'server'
	],
	#category : 'MCP-Server-Protocol',
	#package : 'MCP-Server',
	#tag : 'Protocol'
}

{ #category : 'encoding' }
MCPStateless2026Protocol class >> decodeMcpNameHeader: aHeaderString [
	"Decode `=?base64?<b64>?=` encoded Mcp-Name header values (supporting standard Base64 and Base64URL) back to UTF-8 String."

	| trimmed b64 normalized bytes |
	aHeaderString ifNil: [ ^ nil ].
	trimmed := aHeaderString trimBoth.
	((trimmed beginsWith: '=?base64?') and: [
		 (trimmed endsWith: '?=') and: [ trimmed size >= 11 ] ]) ifFalse: [
		^ aHeaderString ].
	b64 := trimmed copyFrom: 10 to: trimmed size - 2.
	normalized := (b64 copyReplaceAll: '-' with: '+') copyReplaceAll: '_' with: '/'.
	[ (normalized size \\ 4) ~= 0 ] whileTrue: [ normalized := normalized , '=' ].
	bytes := [ ZnBase64Encoder new decode: normalized ]
		         on: Error
		         do: [
			         MCPError signalHeaderMismatch:
				         'Malformed =?base64?...?= encoding in Mcp-Name header.' ].
	^ [ bytes utf8Decoded ]
		  on: Error
		  do: [
			  MCPError signalHeaderMismatch:
				  'Invalid UTF-8 inside =?base64?...?= Mcp-Name header.' ]
]

{ #category : 'instance creation' }
MCPStateless2026Protocol class >> on: anMCPServer [

	^ self new
		  server: anMCPServer;
		  yourself
]

{ #category : 'constants' }
MCPStateless2026Protocol class >> protocolVersion [

	^ '2026-07-28'
]

{ #category : 'constants' }
MCPStateless2026Protocol class >> supportedModernVersions [

	^ #( '2026-07-28' )
]

{ #category : 'dispatching' }
MCPStateless2026Protocol >> dispatchMessage: anMCPJsonRpcMessage headers: aHeadersDictionary responseHeaders: responseHeaders isHttp: isHttpBoolean [

	| metaVersion clientCaps method params |
	anMCPJsonRpcMessage isNotification ifTrue: [
		anMCPJsonRpcMessage method = 'notifications/cancelled' ifTrue: [
			| rawParams reqId scopeKey |
			rawParams := anMCPJsonRpcMessage params.
			reqId := rawParams isDictionary
				         ifTrue: [ rawParams at: 'requestId' ifAbsent: [ nil ] ]
				         ifFalse: [ nil ].
			scopeKey := server
				            resolveClientScopeFromHeaders: aHeadersDictionary
				            isHttp: isHttpBoolean
				            modern: true.
			server cancelToolWorkerForRequestId: reqId scope: scopeKey ].
		^ nil ].
	anMCPJsonRpcMessage isResponse ifTrue: [ ^ nil ].
	anMCPJsonRpcMessage isRequest ifFalse: [
		MCPError signalInvalidRequest: 'Server expected a JSON-RPC request.' ].
	params := anMCPJsonRpcMessage paramsDictionary.
	metaVersion := anMCPJsonRpcMessage metaProtocolVersion.
	(metaVersion isNil or: [ metaVersion isString not or: [ metaVersion isEmpty ] ]) ifTrue: [
		MCPError signalInvalidParams:
			'Missing required params._meta["io.modelcontextprotocol/protocolVersion"] in stateless 2026-07-28 request.' ].
	(self class supportedModernVersions includes: metaVersion) ifFalse: [
		MCPError
			signalUnsupportedProtocolVersion: metaVersion
			supported: server supportedProtocolVersions ].
	clientCaps := anMCPJsonRpcMessage metaClientCapabilities.
	(clientCaps notNil and: [ clientCaps isDictionary ]) ifFalse: [
		MCPError signalInvalidParams:
			'Missing required params._meta["io.modelcontextprotocol/clientCapabilities"] object in stateless 2026-07-28 request.' ].
	method := anMCPJsonRpcMessage method.
	isHttpBoolean ifTrue: [
		self
			validateHttpHeaders: aHeadersDictionary
			method: method
			params: params
			metaVersion: metaVersion.
		responseHeaders at: 'MCP-Protocol-Version' put: metaVersion ].
	self validateServerFeatureForMethod: method.
	method = 'server/discover' ifTrue: [ ^ self handleServerDiscover ].
	method = 'tools/list' ifTrue: [ ^ server buildToolsListResultModern: true ].
	method = 'tools/call' ifTrue: [
		| scopeKey |
		scopeKey := server
			            resolveClientScopeFromHeaders: aHeadersDictionary
			            isHttp: isHttpBoolean
			            modern: true.
		^ server
			  buildToolsCallResultFor: params
			  modern: true
			  requestId: anMCPJsonRpcMessage id
			  scope: scopeKey ].
	method = 'resources/list' ifTrue: [ ^ server buildResourcesListResultModern: true ].
	method = 'resources/templates/list' ifTrue: [
		^ server buildResourceTemplatesListResultModern: true ].
	method = 'resources/read' ifTrue: [
		^ server buildResourcesReadResultFor: params modern: true ].
	method = 'prompts/list' ifTrue: [ ^ server buildPromptsListResultModern: true ].
	method = 'prompts/get' ifTrue: [ ^ server buildPromptsGetResultFor: params modern: true ].
	method = 'subscriptions/listen' ifTrue: [
		isHttpBoolean ifTrue: [ responseHeaders at: 'X-MCP-Open-SSE' put: 'true' ].
		^ OrderedDictionary new
			  at: 'resultType' put: 'complete';
			  yourself ].
	MCPError signalMethodNotFound: 'Method not found: ' , method
]

{ #category : 'handlers' }
MCPStateless2026Protocol >> handleServerDiscover [

	| meta result |
	meta := OrderedDictionary new
		        at: 'io.modelcontextprotocol/serverInfo' put: server serverInfoDictionary;
		        yourself.
	result := OrderedDictionary new
		          at: 'resultType' put: 'complete';
		          at: 'supportedVersions' put: server supportedProtocolVersions;
		          at: 'capabilities' put: server modernCapabilitiesDictionary;
		          at: '_meta' put: meta;
		          at: 'ttlMs' put: server defaultCacheTtlMs;
		          at: 'cacheScope' put: server cacheScope;
		          yourself.
	server instructions ifNotNil: [ :inst |
		inst notEmpty ifTrue: [ result at: 'instructions' put: inst ] ].
	^ result
]

{ #category : 'accessing' }
MCPStateless2026Protocol >> server [

	^ server
]

{ #category : 'accessing' }
MCPStateless2026Protocol >> server: anMCPServer [

	server := anMCPServer
]

{ #category : 'validation' }
MCPStateless2026Protocol >> validateHttpHeaders: aHeadersDictionary method: aMethodString params: paramsDict metaVersion: metaVersionString [

	| hdrVersion hdrMethod hdrName decodedName expectedName |
	hdrVersion := server headerNamed: 'MCP-Protocol-Version' in: aHeadersDictionary.
	(hdrVersion isNil or: [ hdrVersion ~= metaVersionString ]) ifTrue: [
		MCPError signalHeaderMismatch:
			'MCP-Protocol-Version header must match _meta["io.modelcontextprotocol/protocolVersion"].' ].
	hdrMethod := server headerNamed: 'Mcp-Method' in: aHeadersDictionary.
	(hdrMethod isNil or: [ hdrMethod ~= aMethodString ]) ifTrue: [
		MCPError signalHeaderMismatch:
			'Mcp-Method header must be present and match JSON-RPC method ''' , aMethodString , '''.' ].
	aMethodString = 'tools/call' ifTrue: [
		expectedName := paramsDict at: 'name' ifAbsent: [ nil ].
		hdrName := server headerNamed: 'Mcp-Name' in: aHeadersDictionary.
		decodedName := self class decodeMcpNameHeader: hdrName.
		(expectedName isNil or: [ decodedName isNil or: [ decodedName ~= expectedName asString ] ])
			ifTrue: [
				MCPError signalHeaderMismatch:
					'Mcp-Name header must match tools/call params.name.' ] ].
	aMethodString = 'resources/read' ifTrue: [
		expectedName := paramsDict at: 'uri' ifAbsent: [ nil ].
		hdrName := server headerNamed: 'Mcp-Name' in: aHeadersDictionary.
		decodedName := self class decodeMcpNameHeader: hdrName.
		(expectedName isNil or: [ decodedName isNil or: [ decodedName ~= expectedName asString ] ])
			ifTrue: [
				MCPError signalHeaderMismatch:
					'Mcp-Name header must match resources/read params.uri.' ] ].
	aMethodString = 'prompts/get' ifTrue: [
		expectedName := paramsDict at: 'name' ifAbsent: [ nil ].
		hdrName := server headerNamed: 'Mcp-Name' in: aHeadersDictionary.
		decodedName := self class decodeMcpNameHeader: hdrName.
		(expectedName isNil or: [ decodedName isNil or: [ decodedName ~= expectedName asString ] ])
			ifTrue: [
				MCPError signalHeaderMismatch:
					'Mcp-Name header must match prompts/get params.name.' ] ]
]

{ #category : 'validation' }
MCPStateless2026Protocol >> validateServerFeatureForMethod: aMethodString [
	"Per MCP 2026-07-28, calling a method belonging to a capability the server does not advertise is -32601 Method Not Found (HTTP 404); -32021 is reserved for missing *client* capabilities."

	((aMethodString beginsWith: 'tools/') and: [ server hasToolsCapability not ]) ifTrue: [
		MCPError signalMethodNotFound: 'Server does not advertise tools capability: ' , aMethodString ].
	((aMethodString beginsWith: 'resources/') and: [ server hasResourcesCapability not ])
		ifTrue: [
			MCPError signalMethodNotFound:
				'Server does not advertise resources capability: ' , aMethodString ].
	((aMethodString beginsWith: 'prompts/') and: [ server hasPromptsCapability not ]) ifTrue: [
		MCPError signalMethodNotFound: 'Server does not advertise prompts capability: ' , aMethodString ].
	((aMethodString beginsWith: 'subscriptions/') and: [
		 server hasSubscriptionsCapability not ]) ifTrue: [
		MCPError signalMethodNotFound:
			'Server does not advertise subscriptions capability: ' , aMethodString ]
]
