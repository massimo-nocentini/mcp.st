"
I host an `MCPServer` over Streamable HTTP using an unmanaged `ZnMultiThreadedServer` (so saving an image never registers an auto-restarting server in `ZnServer managedServers`).

Security controls:
- Binds strictly to `#[ 127 0 0 1 ]` loopback by default (`port: 0` ephemeral port supported), with `maximumEntitySize: 16 MiB`.
- Validates `Host` against loopback hostnames when bound to loopback.
- Allows missing `Origin` (standard CLI MCP clients), but rejects `'null'` and non-loopback `Origin` headers with `403 Forbidden` (DNS-rebinding mitigation).
- Supports both legacy `2025-*` (`POST`, `GET` SSE, `DELETE` session) and modern stateless `2026-07-28` (`POST` with `MCP-Protocol-Version`, `Mcp-Method`, `Mcp-Name`, plus `405` on legacy `GET`/`DELETE`).
"
Class {
	#name : 'MCPZnHttpServer',
	#superclass : 'Object',
	#instVars : [
		'server',
		'znServer',
		'port',
		'bindingAddress',
		'endpointPath',
		'maximumEntitySize',
		'activeSseStreams',
		'mutex'
	],
	#category : 'MCP-Transport-HTTP',
	#package : 'MCP-Transport-HTTP'
}

{ #category : 'instance creation' }
MCPZnHttpServer class >> on: anMCPServer port: portInteger [

	^ self new
		  server: anMCPServer;
		  port: portInteger;
		  yourself
]

{ #category : 'accessing' }
MCPZnHttpServer >> actualPort [

	(znServer notNil and: [ znServer isRunning and: [ znServer serverSocket notNil ] ])
		ifTrue: [ ^ znServer serverSocket localPort ].
	^ port
]

{ #category : 'accessing' }
MCPZnHttpServer >> bindingAddress [

	^ bindingAddress
]

{ #category : 'accessing' }
MCPZnHttpServer >> bindingAddress: aByteArray [

	bindingAddress := aByteArray
]

{ #category : 'streaming' }
MCPZnHttpServer >> broadcastSseNotification: aPayloadDictionary [

	| json active |
	json := server jsonCodec encode: aPayloadDictionary.
	active := mutex critical: [ activeSseStreams asArray ].
	active do: [ :entity | entity pushEventType: 'message' data: json ]
]

{ #category : 'configuration' }
MCPZnHttpServer >> clientConfigJson [
	"Return a ready-to-paste MCP client JSON configuration snippet (including Authorization header when required)."

	| entry mcpServers root |
	entry := OrderedDictionary new.
	entry at: 'url' put: self endpointUrl.
	server requiresAuthentication ifTrue: [
		server ensureAuthTokenIfRequired.
		entry
			at: 'headers'
			put: (OrderedDictionary new
					 at: 'Authorization' put: 'Bearer ' , server authToken;
					 yourself) ].
	mcpServers := OrderedDictionary new
		              at: server serverName put: entry;
		              yourself.
	root := OrderedDictionary new
		        at: 'mcpServers' put: mcpServers;
		        yourself.
	^ server jsonCodec encode: root
]

{ #category : 'accessing' }
MCPZnHttpServer >> endpointPath [

	^ endpointPath
]

{ #category : 'accessing' }
MCPZnHttpServer >> endpointPath: aPathString [

	endpointPath := aPathString
]

{ #category : 'accessing' }
MCPZnHttpServer >> endpointUrl [

	^ 'http://127.0.0.1:' , self actualPort printString , endpointPath
]

{ #category : 'private' }
MCPZnHttpServer >> extractHeadersDictionaryFrom: aZnRequest [

	| dict |
	dict := OrderedDictionary new.
	aZnRequest headers headersDo: [ :k :v | dict at: k asString put: v asString ].
	^ dict
]

{ #category : 'handling' }
MCPZnHttpServer >> handleDelete: aZnRequest headers: reqHeaders [

	| hdrVer sid removed |
	hdrVer := server headerNamed: 'MCP-Protocol-Version' in: reqHeaders.
	(hdrVer notNil and: [ hdrVer >= '2026-07-28' ]) ifTrue: [
		^ self jsonErrorResponseStatus: 405 code: -32600 message: 'DELETE is not used in stateless MCP 2026-07-28.' ].
	[ server verifyHttpAuthorizationIn: reqHeaders ]
		on: MCPError
		do: [ :ex |
			^ self
				  jsonErrorResponseStatus: ex httpStatusCode
				  code: ex code
				  message: ex messageText ].
	sid := server headerNamed: 'Mcp-Session-Id' in: reqHeaders.
	(sid isNil or: [ sid isEmpty ]) ifTrue: [
		^ self jsonErrorResponseStatus: 400 code: -32600 message: 'Missing Mcp-Session-Id header.' ].
	removed := server deleteSessionId: sid.
	^ removed
		  ifTrue: [
			  | okResp |
			  okResp := ZnResponse statusCode: 200.
			  okResp headers at: 'Content-Length' put: '0'.
			  okResp ]
		  ifFalse: [ ZnResponse notFound: aZnRequest uri ]
]

{ #category : 'handling' }
MCPZnHttpServer >> buildSseResponse [

	| sse resp |
	sse := MCPSseStreamingEntity new.
	mutex critical: [ activeSseStreams add: sse ].
	sse onClose: [ mutex critical: [ activeSseStreams remove: sse ifAbsent: [ ] ] ].
	resp := ZnResponse ok: sse.
	"Never emit `Content-Length: nil` on a streaming entity; close connection when stream ends."
	resp headers removeKey: 'Content-Length' ifAbsent: [ ].
	resp headers
		at: 'Cache-Control' put: 'no-cache';
		at: 'Connection' put: 'close'.
	^ resp
]

{ #category : 'handling' }
MCPZnHttpServer >> handleGetSse: aZnRequest headers: reqHeaders [

	| hdrVer |
	hdrVer := server headerNamed: 'MCP-Protocol-Version' in: reqHeaders.
	(hdrVer notNil and: [ hdrVer >= '2026-07-28' ]) ifTrue: [
		^ self
			  jsonErrorResponseStatus: 405
			  code: -32600
			  message: 'GET SSE is replaced by subscriptions/listen in MCP 2026-07-28.' ].
	[
		server verifyHttpAuthorizationIn: reqHeaders.
		server validateLegacySessionHeaderIn: reqHeaders ]
		on: MCPError
		do: [ :ex |
			^ self
				  jsonErrorResponseStatus: ex httpStatusCode
				  code: ex code
				  message: ex messageText ].
	^ self buildSseResponse
]

{ #category : 'handling' }
MCPZnHttpServer >> handlePost: aZnRequest headers: reqHeaders [

	| body outcome status respHeaders respBody znResp |
	body := aZnRequest entity
		        ifNil: [ '' ]
		        ifNotNil: [ :ent |
			        ent contents
				        ifNil: [ '' ]
				        ifNotNil: [ :c |
					        c isString
						        ifTrue: [ c ]
						        ifFalse: [ c asByteArray utf8Decoded ] ] ].
	outcome := server handleHttpJsonBody: body headers: reqHeaders.
	status := outcome at: #status.
	respHeaders := outcome at: #headers ifAbsent: [ OrderedDictionary new ].
	(respHeaders at: 'X-MCP-Open-SSE' ifAbsent: [ nil ]) = 'true' ifTrue: [
		respHeaders removeKey: 'X-MCP-Open-SSE' ifAbsent: [ ].
		znResp := self buildSseResponse.
		respHeaders keysAndValuesDo: [ :k :v | znResp headers at: k put: v ].
		^ znResp ].
	respBody := outcome at: #body ifAbsent: [ nil ].
	znResp := respBody
		          ifNil: [
			          | acceptedResp |
			          acceptedResp := ZnResponse statusCode: status.
			          acceptedResp headers at: 'Content-Length' put: '0'.
			          acceptedResp ]
		          ifNotNil: [
			          (ZnResponse statusCode: status)
				          entity: (ZnEntity with: respBody type: ZnMimeType applicationJson);
				          yourself ].
	respHeaders keysAndValuesDo: [ :k :v | znResp headers at: k put: v ].
	^ znResp
]

{ #category : 'handling' }
MCPZnHttpServer >> handleRequest: aZnRequest [

	| path reqHeaders method |
	path := '/' , ('/' join: (aZnRequest uri segments ifNil: [ #(  ) ])).
	path = endpointPath ifFalse: [ ^ ZnResponse notFound: aZnRequest uri ].
	reqHeaders := self extractHeadersDictionaryFrom: aZnRequest.
	(self isAllowedHostAndOrigin: reqHeaders) ifFalse: [
		^ self
			  jsonErrorResponseStatus: 403
			  code: -32600
			  message: 'Forbidden Host or Origin header (DNS-rebinding protection).' ].
	method := aZnRequest method asUppercase.
	method = 'POST' ifTrue: [ ^ self handlePost: aZnRequest headers: reqHeaders ].
	method = 'GET' ifTrue: [ ^ self handleGetSse: aZnRequest headers: reqHeaders ].
	method = 'DELETE' ifTrue: [ ^ self handleDelete: aZnRequest headers: reqHeaders ].
	^ ZnResponse methodNotAllowed: aZnRequest
]

{ #category : 'initialization' }
MCPZnHttpServer >> initialize [

	super initialize.
	port := 8099.
	bindingAddress := #[ 127 0 0 1 ].
	endpointPath := '/mcp'.
	maximumEntitySize := 16 * 1024 * 1024.
	activeSseStreams := IdentitySet new.
	mutex := Semaphore forMutualExclusion
]

{ #category : 'security' }
MCPZnHttpServer >> isAllowedHostAndOrigin: reqHeaders [

	| host origin |
	bindingAddress = #[ 127 0 0 1 ] ifTrue: [
		host := server headerNamed: 'Host' in: reqHeaders.
		(host notNil and: [ (self isLoopbackHostAuthority: host) not ]) ifTrue: [
			^ false ] ].
	origin := server headerNamed: 'Origin' in: reqHeaders.
	origin ifNil: [ ^ true ].
	origin := origin trimBoth asLowercase.
	(origin isEmpty or: [ origin = 'null' ]) ifTrue: [ ^ false ].
	((origin beginsWith: 'http://') or: [ origin beginsWith: 'https://' ]) ifFalse: [
		^ false ].
	^ self isLoopbackOriginUrl: origin
]

{ #category : 'security' }
MCPZnHttpServer >> isLoopbackHostAuthority: anAuthorityString [

	| trimmed hostPart |
	trimmed := anAuthorityString trimBoth asLowercase.
	trimmed isEmpty ifTrue: [ ^ false ].
	"Reject userinfo components such as `localhost:80@evil.com`."
	(trimmed includes: $@) ifTrue: [ ^ false ].
	(trimmed beginsWith: '[::1]') ifTrue: [
		^ trimmed = '[::1]' or: [ trimmed beginsWith: '[::1]:' ] ].
	hostPart := (trimmed includes: $:)
		            ifTrue: [ trimmed copyUpTo: $: ]
		            ifFalse: [ trimmed ].
	^ #( '127.0.0.1' 'localhost' ) includes: hostPart
]

{ #category : 'security' }
MCPZnHttpServer >> isLoopbackOriginUrl: aLowercaseOriginString [

	| afterScheme authority |
	afterScheme := (aLowercaseOriginString beginsWith: 'https://')
		               ifTrue: [ aLowercaseOriginString allButFirst: 'https://' size ]
		               ifFalse: [ aLowercaseOriginString allButFirst: 'http://' size ].
	authority := (afterScheme includes: $/)
		             ifTrue: [ afterScheme copyUpTo: $/ ]
		             ifFalse: [ afterScheme ].
	^ self isLoopbackHostAuthority: authority
]

{ #category : 'testing' }
MCPZnHttpServer >> isRunning [

	^ znServer notNil and: [ znServer isRunning ]
]

{ #category : 'private' }
MCPZnHttpServer >> jsonErrorResponseStatus: statusInteger code: codeInteger message: messageString [

	| payload |
	payload := MCPJsonRpcMessage
		           errorResponseForId: nil
		           code: codeInteger
		           message: messageString
		           data: nil.
	^ (ZnResponse statusCode: statusInteger)
		  entity: (ZnEntity with: (server jsonCodec encode: payload) type: ZnMimeType applicationJson);
		  yourself
]

{ #category : 'accessing' }
MCPZnHttpServer >> maximumEntitySize [

	^ maximumEntitySize
]

{ #category : 'accessing' }
MCPZnHttpServer >> maximumEntitySize: anInteger [

	maximumEntitySize := anInteger
]

{ #category : 'accessing' }
MCPZnHttpServer >> port [

	^ port
]

{ #category : 'accessing' }
MCPZnHttpServer >> port: anInteger [

	port := anInteger
]

{ #category : 'accessing' }
MCPZnHttpServer >> server [

	^ server
]

{ #category : 'accessing' }
MCPZnHttpServer >> server: anMCPServer [

	server := anMCPServer
]

{ #category : 'lifecycle' }
MCPZnHttpServer >> start [

	self isRunning ifTrue: [ ^ self ].
	server ensureAuthTokenIfRequired.
	"Use ZnMultiThreadedServer directly and unregister from ManagedServers so saving an image never auto-restarts an elevated server silently."
	znServer := ZnMultiThreadedServer on: port.
	ZnServer unregister: znServer.
	znServer
		bindingAddress: bindingAddress;
		maximumEntitySize: maximumEntitySize;
		delegate: self.
	znServer start.
	^ self
]

{ #category : 'lifecycle' }
MCPZnHttpServer >> stop [

	| streams |
	streams := mutex critical: [
		           | copy |
		           copy := activeSseStreams asArray.
		           activeSseStreams removeAll.
		           copy ].
	streams do: [ :s | s closeStream ].
	znServer ifNotNil: [
		ZnServer unregister: znServer.
		[ znServer stop ] on: Error do: [ ].
		znServer := nil ]
]
