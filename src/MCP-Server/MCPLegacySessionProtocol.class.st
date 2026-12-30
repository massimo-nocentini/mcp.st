"
I handle legacy stateful MCP protocol revisions (`2025-11-25`, `2025-06-18`, `2025-03-26`, and `2024-11-05`), including `initialize` / `notifications/initialized`, `Mcp-Session-Id` session tracking, `ping`, `-32002` resource-not-found errors, and JSON-RPC 2.0 batch arrays (`2025-03-26`).
"
Class {
	#name : 'MCPLegacySessionProtocol',
	#superclass : 'Object',
	#instVars : [
		'server'
	],
	#category : 'MCP-Server-Protocol',
	#package : 'MCP-Server',
	#tag : 'Protocol'
}

{ #category : 'constants' }
MCPLegacySessionProtocol class >> defaultVersion [

	^ '2025-11-25'
]

{ #category : 'instance creation' }
MCPLegacySessionProtocol class >> on: anMCPServer [

	^ self new
		  server: anMCPServer;
		  yourself
]

{ #category : 'constants' }
MCPLegacySessionProtocol class >> supportedLegacyVersions [

	^ #( '2025-11-25' '2025-06-18' '2025-03-26' '2024-11-05' )
]

{ #category : 'dispatching' }
MCPLegacySessionProtocol >> dispatchMessage: anMCPJsonRpcMessage headers: aHeadersDictionary responseHeaders: responseHeaders isHttp: isHttpBoolean [

	| method params hdrVer |
	isHttpBoolean ifTrue: [
		hdrVer := server headerNamed: 'MCP-Protocol-Version' in: aHeadersDictionary.
		(hdrVer notNil and: [ (self class supportedLegacyVersions includes: hdrVer) not ])
			ifTrue: [
				MCPError
					signalCode: -32600
					message: 'Unsupported legacy MCP-Protocol-Version header: ' , hdrVer asString
					httpStatus: 400 ] ].
	anMCPJsonRpcMessage isNotification ifTrue: [
		isHttpBoolean ifTrue: [ server validateLegacySessionHeaderIn: aHeadersDictionary ].
		self
			handleNotification: anMCPJsonRpcMessage
			headers: aHeadersDictionary
			isHttp: isHttpBoolean.
		^ nil ].
	anMCPJsonRpcMessage isResponse ifTrue: [
		isHttpBoolean ifTrue: [ server validateLegacySessionHeaderIn: aHeadersDictionary ].
		^ nil ].
	anMCPJsonRpcMessage isRequest ifFalse: [
		MCPError signalInvalidRequest: 'Server expected a JSON-RPC request or notification.' ].
	isHttpBoolean ifTrue: [
		anMCPJsonRpcMessage method = 'initialize' ifFalse: [
			server validateLegacySessionHeaderIn: aHeadersDictionary ] ].
	method := anMCPJsonRpcMessage method.
	params := anMCPJsonRpcMessage paramsDictionary.
	method = 'initialize' ifTrue: [
		^ self handleInitialize: params responseHeaders: responseHeaders isHttp: isHttpBoolean ].
	method = 'ping' ifTrue: [ ^ OrderedDictionary new ].
	method = 'tools/list' ifTrue: [ ^ server buildToolsListResultModern: false ].
	method = 'tools/call' ifTrue: [
		| scopeKey |
		scopeKey := server
			            resolveClientScopeFromHeaders: aHeadersDictionary
			            isHttp: isHttpBoolean
			            modern: false.
		^ server
			  buildToolsCallResultFor: params
			  modern: false
			  requestId: anMCPJsonRpcMessage id
			  scope: scopeKey ].
	method = 'resources/list' ifTrue: [ ^ server buildResourcesListResultModern: false ].
	method = 'resources/templates/list' ifTrue: [
		^ server buildResourceTemplatesListResultModern: false ].
	method = 'resources/read' ifTrue: [
		^ server buildResourcesReadResultFor: params modern: false ].
	method = 'prompts/list' ifTrue: [ ^ server buildPromptsListResultModern: false ].
	method = 'prompts/get' ifTrue: [ ^ server buildPromptsGetResultFor: params modern: false ].
	method = 'logging/setLevel' ifTrue: [ ^ OrderedDictionary new ].
	MCPError signalCode: -32601 message: 'Method not found: ' , method httpStatus: 200
]

{ #category : 'handlers' }
MCPLegacySessionProtocol >> handleInitialize: paramsDict responseHeaders: responseHeaders isHttp: isHttpBoolean [

	| requested negotiated sessionId result |
	requested := (paramsDict at: 'protocolVersion' ifAbsent: [ self class defaultVersion ]) asString.
	negotiated := (self class supportedLegacyVersions includes: requested)
		              ifTrue: [ requested ]
		              ifFalse: [ self class defaultVersion ].
	isHttpBoolean ifTrue: [
		sessionId := server registerNewSessionForVersion: negotiated.
		responseHeaders at: 'Mcp-Session-Id' put: sessionId ].
	result := OrderedDictionary new
		          at: 'protocolVersion' put: negotiated;
		          at: 'capabilities' put: server legacyCapabilitiesDictionary;
		          at: 'serverInfo' put: server serverInfoDictionary;
		          yourself.
	server instructions ifNotNil: [ :inst |
		inst notEmpty ifTrue: [ result at: 'instructions' put: inst ] ].
	^ result
]

{ #category : 'handlers' }
MCPLegacySessionProtocol >> handleNotification: anMCPJsonRpcMessage [

	^ self
		  handleNotification: anMCPJsonRpcMessage
		  headers: OrderedDictionary new
		  isHttp: false
]

{ #category : 'handlers' }
MCPLegacySessionProtocol >> handleNotification: anMCPJsonRpcMessage headers: aHeadersDictionary isHttp: isHttpBoolean [
	"Accept notifications/initialized, notifications/cancelled (strictly scoped by clientScope + requestId), notifications/roots/list_changed."

	anMCPJsonRpcMessage method = 'notifications/cancelled' ifTrue: [
		| rawParams reqId scopeKey |
		rawParams := anMCPJsonRpcMessage params.
		reqId := rawParams isDictionary
			         ifTrue: [ rawParams at: 'requestId' ifAbsent: [ nil ] ]
			         ifFalse: [ nil ].
		scopeKey := server
			            resolveClientScopeFromHeaders: aHeadersDictionary
			            isHttp: isHttpBoolean
			            modern: false.
		server cancelToolWorkerForRequestId: reqId scope: scopeKey ].
	^ self
]

{ #category : 'accessing' }
MCPLegacySessionProtocol >> server [

	^ server
]

{ #category : 'accessing' }
MCPLegacySessionProtocol >> server: anMCPServer [

	server := anMCPServer
]
