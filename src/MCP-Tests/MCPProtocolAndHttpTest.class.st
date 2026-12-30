Class {
	#name : 'MCPProtocolAndHttpTest',
	#superclass : 'TestCase',
	#category : 'MCP-Tests',
	#package : 'MCP-Tests'
}

{ #category : 'helpers' }
MCPProtocolAndHttpTest >> sampleServer [

	| srv |
	srv := MCPServer new
		       serverName: 'test-mcp';
		       serverVersion: '1.2.3';
		       yourself.
	srv addTool: ((MCPTool
			  named: 'add'
			  description: 'Add two integers'
			  handler: [ :args | ((args at: 'a') + (args at: 'b')) printString ])
			 inputSchema: (OrderedDictionary new
					  at: 'type' put: 'object';
					  at: 'properties'
					  put: (OrderedDictionary new
							   at: 'a' put: (OrderedDictionary new at: 'type' put: 'integer'; yourself);
							   at: 'b' put: (OrderedDictionary new at: 'type' put: 'integer'; yourself);
							   yourself);
					  at: 'required' put: #( 'a' 'b' );
					  at: 'additionalProperties' put: false;
					  yourself);
			 yourself).
	srv addResource: (MCPResource
			 uri: 'test://hello'
			 name: 'Hello'
			 mimeType: 'text/plain'
			 readBlock: [ 'hello world' ]).
	srv addResourceTemplate: (MCPResourceTemplate
			 uriTemplate: 'test://item/{id}'
			 name: 'Item'
			 mimeType: 'text/plain'
			 readBlock: [ :b | 'item=' , (b at: 'id') ]).
	srv addPrompt: (MCPPrompt
			 named: 'greet'
			 description: 'Greet user'
			 arguments: #(  )
			 handler: [ :args | 'Hello ' , (args at: 'who' ifAbsent: [ 'Pharo' ]) ]).
	^ srv
]

{ #category : 'tests' }
MCPProtocolAndHttpTest >> testHttpSecurityGuardsAuthTokensAndUnmanagedLifecycle [

	| srv http baseUrl rawResp devSrv devHttp client |
	srv := self sampleServer.
	http := MCPZnHttpServer on: srv port: 0.
	http start.
	[
		"Unmanaged: never registered in ZnServer managedServers"
		self deny: (ZnServer managedServers anySatisfy: [ :s | s port = http actualPort ]).
		baseUrl := http endpointUrl.

		"Origin: null and non-loopback Origin are rejected with 403"
		rawResp := ZnClient new
			           url: baseUrl;
			           headerAt: 'Origin' put: 'null';
			           entity: (ZnEntity with: '{"jsonrpc":"2.0","id":1,"method":"ping"}' type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: rawResp statusLine code equals: 403.

		rawResp := ZnClient new
			           url: baseUrl;
			           headerAt: 'Origin' put: 'https://attacker.example';
			           entity: (ZnEntity with: '{"jsonrpc":"2.0","id":1,"method":"ping"}' type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: rawResp statusLine code equals: 403.

		rawResp := ZnClient new
			           url: baseUrl;
			           headerAt: 'Origin' put: 'http://localhost:80@evil.com';
			           entity: (ZnEntity with: '{"jsonrpc":"2.0","id":1,"method":"ping"}' type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: rawResp statusLine code equals: 403.

		"Loopback Origin is permitted"
		rawResp := ZnClient new
			           url: baseUrl;
			           headerAt: 'Origin' put: 'http://127.0.0.1:3000';
			           entity: (ZnEntity with: '{"jsonrpc":"2.0","id":1,"method":"ping"}' type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: rawResp statusLine code equals: 200 ]
		ensure: [ http stop ].

	"Elevated #development profile auto-generates Bearer token and rejects unauthenticated HTTP calls with 401"
	devSrv := self sampleServer
		          capabilityProfile: #development;
		          yourself.
	self assert: (devSrv authToken notNil and: [ devSrv authToken notEmpty ]).
	devHttp := MCPZnHttpServer on: devSrv port: 0.
	devHttp start.
	[
		client := MCPClient on: (MCPStreamableHttpClientTransport url: devHttp endpointUrl).
		self should: [ client connect ] raise: MCPError.

		client transport authToken: devSrv authToken.
		client connect.
		self assert: client isConnected.
		self assert: (client callToolText: 'add' arguments: (OrderedDictionary new at: 'a' put: 4; at: 'b' put: 5; yourself)) equals: '9' ]
		ensure: [ devHttp stop ]
]

{ #category : 'tests' }
MCPProtocolAndHttpTest >> testLegacy2025StatefulSessionBatchAndDeleteOverLiveHttp [

	| srv http transport client tools sum contents batchResp delResp |
	srv := self sampleServer
		       requireKnownLegacySessions: true;
		       yourself.
	http := MCPZnHttpServer on: srv port: 0.
	http start.
	[
		transport := MCPStreamableHttpClientTransport url: http endpointUrl.
		client := (MCPClient on: transport)
			          useLegacy2025;
			          yourself.
		client connect.
		self assert: client isConnected.
		self assert: transport sessionId notNil.

		tools := client listTools.
		self assert: tools size equals: 1.
		sum := client
			       callToolText: 'add'
			       arguments: (OrderedDictionary new at: 'a' put: 10; at: 'b' put: 32; yourself).
		self assert: sum equals: '42'.

		contents := client readResource: 'test://item/77'.
		self assert: (contents first at: 'text') equals: 'item=77'.

		"Missing resource in legacy 2025 signals -32002"
		[
			client readResource: 'test://missing'.
			self fail ]
			on: MCPError
			do: [ :err | self assert: err code equals: -32002 ].

		"JSON-RPC batch array: partial invalid items do not discard valid replies, and legacy _meta.progressToken is permitted"
		batchResp := srv jsonCodec decode: (transport
				              sendJson: '[{"jsonrpc":"2.0","id":1,"method":"ping","params":{"_meta":{"progressToken":"p1"}}},{"jsonrpc":"2.0","method":"notifications/initialized"},{"invalid":true},{"jsonrpc":"2.0","id":"two","method":"ping"}]'
				              headers: OrderedDictionary new).
		self assert: batchResp size equals: 3.
		self assert: (batchResp first at: 'id') equals: 1.
		self assert: (((batchResp second) at: 'error') at: 'code') equals: -32600.
		self assert: (batchResp third at: 'id') equals: 'two'.

		"Raw TCP socket check on GET /mcp SSE: immediate 200 OK headers with NO Content-Length: nil"
		[
			| sock rawReq chunk headerText |
			sock := Socket newTCP.
			[
				sock connectTo: #[ 127 0 0 1 ] port: http actualPort waitForConnectionFor: 5.
				rawReq := 'GET /mcp HTTP/1.1' , String crlf
					          , 'Host: 127.0.0.1:' , http actualPort printString , String crlf
					          , 'Accept: text/event-stream' , String crlf
					          , 'Mcp-Session-Id: ' , transport sessionId , String crlf , String crlf.
				sock sendData: rawReq utf8Encoded.
				sock waitForDataFor: 3.
				chunk := ByteArray new: 1024.
				headerText := (chunk copyFrom: 1 to: (sock receiveDataInto: chunk)) utf8Decoded.
				self assert: (headerText includesSubstring: '200 OK').
				self assert: (headerText asLowercase includesSubstring: 'text/event-stream').
				self deny: (headerText asLowercase includesSubstring: 'content-length: nil').
				self assert: (headerText includesSubstring: ': connected') ]
				ensure: [ [ sock closeAndDestroy ] on: Error do: [ ] ] ] value.

		"DELETE /mcp closes legacy session, and deleted session returns HTTP 404 (not 200); bad legacy version returns HTTP 400"
		srv requireKnownLegacySessions: false.
		delResp := ZnClient new
			           url: http endpointUrl;
			           headerAt: 'Mcp-Session-Id' put: transport sessionId;
			           delete;
			           response.
		self assert: delResp statusLine code equals: 200.

		delResp := ZnClient new
			           url: http endpointUrl;
			           headerAt: 'Mcp-Session-Id' put: transport sessionId;
			           entity: (ZnEntity with: '{"jsonrpc":"2.0","id":9,"method":"tools/list"}' type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: delResp statusLine code equals: 404.

		delResp := ZnClient new
			           url: http endpointUrl;
			           headerAt: 'MCP-Protocol-Version' put: '1999-01-01';
			           entity: (ZnEntity with: '{"jsonrpc":"2.0","id":10,"method":"ping"}' type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: delResp statusLine code equals: 400.

		"SSE response stream forwards notifications to notificationHandler and ignores server requests with same id"
		[
			| sseNotifs sseTransport extracted |
			sseNotifs := OrderedCollection new.
			sseTransport := (MCPStreamableHttpClientTransport url: http endpointUrl)
				                notificationHandler: [ :n | sseNotifs add: n ];
				                yourself.
			extracted := sseTransport
				             extractJsonFromSseBody:
					             'data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"p":1}}' , String lf , String lf
					             , 'data: {"jsonrpc":"2.0","id":7,"method":"ping"}' , String lf , String lf
					             , 'data: {"jsonrpc":"2.0","id":7,"result":{"ok":true}}' , String lf , String lf
					             , 'data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"p":2}}' , String lf , String lf
				             expectedId: 7.
			self assert: sseNotifs size equals: 2.
			self assert: (((srv jsonCodec decode: extracted) at: 'result') at: 'ok') equals: true ] value ]
		ensure: [ http stop ]
]

{ #category : 'tests' }
MCPProtocolAndHttpTest >> testStateless2026DiscoverHeadersCacheMetadataAndErrorCodesOverLiveHttp [

	| srv http client discover tools callRes badResp parsedErr getResp unicodeTool unicodeRes |
	srv := self sampleServer.
	unicodeTool := MCPTool
		               named: 'héllo_λ'
		               description: 'Unicode tool name'
		               handler: [ :args | 'unicode-ok' ].
	srv addTool: unicodeTool.
	http := MCPZnHttpServer on: srv port: 0.
	http start.
	[
		client := (MCPClient on: (MCPStreamableHttpClientTransport url: http endpointUrl))
			          useStateless2026;
			          yourself.
		discover := client connect.
		self assert: (discover at: 'resultType') equals: 'complete'.
		self assert: (discover at: 'cacheScope') equals: 'public'.
		self assert: (discover at: 'ttlMs') equals: 30000.
		self assert: ((discover at: 'supportedVersions') includes: '2026-07-28').
		self assert: (((discover at: '_meta') at: 'io.modelcontextprotocol/serverInfo') at: 'name') equals: 'test-mcp'.
		self assert: (client serverInfo at: 'name') equals: 'test-mcp'.

		tools := client listTools.
		self assert: tools size equals: 2.
		callRes := client
			           callTool: 'add'
			           arguments: (OrderedDictionary new at: 'a' put: 7; at: 'b' put: 8; yourself).
		self assert: (callRes at: 'resultType') equals: 'complete'.
		self assert: ((callRes at: 'content') first at: 'text') equals: '15'.

		"Non-ASCII Mcp-Name (=?base64?...?=) round-trips cleanly between client and server"
		unicodeRes := client callToolText: 'héllo_λ' arguments: OrderedDictionary new.
		self assert: unicodeRes equals: 'unicode-ok'.

		"Header mismatch (missing Mcp-Name on tools/call) -> HTTP 400 + -32020"
		badResp := ZnClient new
			           beOneShot;
			           url: http endpointUrl;
			           headerAt: 'MCP-Protocol-Version' put: '2026-07-28';
			           headerAt: 'Mcp-Method' put: 'tools/call';
			           entity: (ZnEntity
					            with: '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"add","arguments":{"a":1,"b":2},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}'
					            type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: badResp statusLine code equals: 400.
		self assert: (((srv jsonCodec decode: badResp entity contents) at: 'error') at: 'code') equals: -32020.

		"Missing _meta or missing clientCapabilities -> HTTP 400 + -32602"
		badResp := ZnClient new
			           beOneShot;
			           url: http endpointUrl;
			           headerAt: 'MCP-Protocol-Version' put: '2026-07-28';
			           headerAt: 'Mcp-Method' put: 'tools/list';
			           entity: (ZnEntity
					            with: '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}'
					            type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: badResp statusLine code equals: 400.
		self assert: (((srv jsonCodec decode: badResp entity contents) at: 'error') at: 'code') equals: -32602.

		"Unsupported protocol version -> HTTP 400 + -32022 with data.requested and data.supported"
		badResp := ZnClient new
			           beOneShot;
			           url: http endpointUrl;
			           headerAt: 'MCP-Protocol-Version' put: '2029-01-01';
			           headerAt: 'Mcp-Method' put: 'server/discover';
			           entity: (ZnEntity
					            with: '{"jsonrpc":"2.0","id":3,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2029-01-01","io.modelcontextprotocol/clientCapabilities":{}}}}'
					            type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: badResp statusLine code equals: 400.
		parsedErr := (srv jsonCodec decode: badResp entity contents) at: 'error'.
		self assert: (parsedErr at: 'code') equals: -32022.
		self assert: ((parsedErr at: 'data') at: 'requested') equals: '2029-01-01'.
		self assert: (((parsedErr at: 'data') at: 'supported') includes: '2026-07-28').

		"Unadvertised server feature (subscriptions disabled by default) -> HTTP 404 + -32601"
		badResp := ZnClient new
			           beOneShot;
			           url: http endpointUrl;
			           headerAt: 'MCP-Protocol-Version' put: '2026-07-28';
			           headerAt: 'Mcp-Method' put: 'subscriptions/listen';
			           entity: (ZnEntity
					            with: '{"jsonrpc":"2.0","id":4,"method":"subscriptions/listen","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}'
					            type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: badResp statusLine code equals: 404.
		self assert: (((srv jsonCodec decode: badResp entity contents) at: 'error') at: 'code') equals: -32601.

		"Unknown method (including legacy initialize sent in 2026-07-28 mode) -> HTTP 404 + -32601"
		badResp := ZnClient new
			           beOneShot;
			           url: http endpointUrl;
			           headerAt: 'MCP-Protocol-Version' put: '2026-07-28';
			           headerAt: 'Mcp-Method' put: 'initialize';
			           entity: (ZnEntity
					            with: '{"jsonrpc":"2.0","id":5,"method":"initialize","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}'
					            type: ZnMimeType applicationJson);
			           post;
			           response.
		self assert: badResp statusLine code equals: 404.
		self assert: (((srv jsonCodec decode: badResp entity contents) at: 'error') at: 'code') equals: -32601.

		"GET SSE is rejected with 405 in stateless 2026-07-28"
		getResp := ZnClient new
			           beOneShot;
			           url: http endpointUrl;
			           headerAt: 'MCP-Protocol-Version' put: '2026-07-28';
			           get;
			           response.
		self assert: getResp statusLine code equals: 405 ]
		ensure: [ http stop ]
]

{ #category : 'tests' }
MCPProtocolAndHttpTest >> testStatelessHttpNotificationsCancelledIgnoresAmbiguousSharedBearerScopeAndCancelsUnambiguousSingleMatch [

	| srv startedA doneA respA sideEffectA startedB doneB respB sideEffectB sharedHeaders callHeadersA callHeadersB cancelHeaders bodyA bodyB cancelBody ambigCancelResp unambigCancelResp decodedA decodedB |
	srv := (MCPServer new
		        serverName: 'shared-bearer-stateless';
		        capabilityProfile: #development;
		        yourself).
	startedA := Semaphore new.
	doneA := Semaphore new.
	sideEffectA := false.
	srv addTool: ((MCPTool
			  named: 'slow_host_a'
			  description: 'Host A tool'
			  handler: [ :args |
				  startedA signal.
				  (Delay forMilliseconds: 250) wait.
				  sideEffectA := true.
				  'host-a-done' ])
			 requiredProfile: #development;
			 yourself).

	startedB := Semaphore new.
	doneB := Semaphore new.
	sideEffectB := false.
	srv addTool: ((MCPTool
			  named: 'slow_host_b'
			  description: 'Host B tool'
			  handler: [ :args |
				  startedB signal.
				  (Delay forMilliseconds: 950) wait.
				  sideEffectB := true.
				  'host-b-done' ])
			 requiredProfile: #development;
			 yourself).

	"Both stateless HTTP hosts share the exact same Authorization: Bearer token and omit X-Mcp-Client-Scope, and both send JSON-RPC id = 1."
	sharedHeaders := OrderedDictionary new
		                 at: 'Authorization' put: 'Bearer ' , srv authToken;
		                 at: 'MCP-Protocol-Version' put: '2026-07-28';
		                 yourself.
	callHeadersA := sharedHeaders copy
		                at: 'Mcp-Method' put: 'tools/call';
		                at: 'Mcp-Name' put: 'slow_host_a';
		                yourself.
	callHeadersB := sharedHeaders copy
		                at: 'Mcp-Method' put: 'tools/call';
		                at: 'Mcp-Name' put: 'slow_host_b';
		                yourself.
	cancelHeaders := sharedHeaders copy
		                 at: 'Mcp-Method' put: 'notifications/cancelled';
		                 yourself.

	bodyA := '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow_host_a","arguments":{},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}'.
	bodyB := '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow_host_b","arguments":{},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}'.
	cancelBody := '{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}'.

	[
		respA := srv handleHttpJsonBody: bodyA headers: callHeadersA.
		doneA signal ] fork.
	[
		respB := srv handleHttpJsonBody: bodyB headers: callHeadersB.
		doneB signal ] fork.

	self deny: (startedA waitTimeoutMilliseconds: 1000).
	self deny: (startedB waitTimeoutMilliseconds: 1000).

	"1. Ambiguous (2 active workers matching fallback Authorization scope + id=1): notifications/cancelled MUST be ignored so neither host cancels the other!"
	ambigCancelResp := srv handleHttpJsonBody: cancelBody headers: cancelHeaders.
	self assert: (ambigCancelResp at: #status) equals: 202.

	"Host A finishes normally without cancellation."
	self deny: (doneA waitTimeoutMilliseconds: 1000).
	self assert: sideEffectA.
	decodedA := srv jsonCodec decode: (respA at: #body).
	self assert: (((decodedA at: 'result') at: 'isError') ifNil: [ false ]) equals: false.
	self
		assert: ((((decodedA at: 'result') at: 'content') first) at: 'text')
		equals: 'host-a-done'.

	"2. Now only Host B remains active for (Authorization scope, id=1) -> 1 unambiguous match! Sending notifications/cancelled now cancels Host B immediately."
	unambigCancelResp := srv handleHttpJsonBody: cancelBody headers: cancelHeaders.
	self assert: (unambigCancelResp at: #status) equals: 202.
	self deny: (doneB waitTimeoutMilliseconds: 500).
	decodedB := srv jsonCodec decode: (respB at: #body).
	self assert: ((decodedB at: 'result') at: 'isError') equals: true.
	(Delay forMilliseconds: 800) wait.
	self deny: sideEffectB
]
