"
I connect an `MCPClient` directly in-memory to an `MCPServer` with zero sockets or OS pipes, running the full JSON-RPC 2.0 + header validation pipeline on both sides (supporting both legacy 2025 stateful handshakes and modern 2026-07-28 stateless requests, native and WebAssembly).
"
Class {
	#name : 'MCPLoopbackTransport',
	#superclass : 'MCPClientTransport',
	#instVars : [
		'server',
		'sessionId',
		'authToken',
		'clientScopeId'
	],
	#category : 'MCP-Core-Transport',
	#package : 'MCP-Core',
	#tag : 'Transport'
}

{ #category : 'instance creation' }
MCPLoopbackTransport class >> on: anMCPServer [

	^ self new
		  server: anMCPServer;
		  yourself
]

{ #category : 'accessing' }
MCPLoopbackTransport >> authToken [

	^ authToken
]

{ #category : 'accessing' }
MCPLoopbackTransport >> authToken: aStringOrNil [

	authToken := aStringOrNil
]

{ #category : 'accessing' }
MCPLoopbackTransport >> clientScopeId [

	^ clientScopeId ifNil: [ clientScopeId := UUID new asString ]
]

{ #category : 'initialization' }
MCPLoopbackTransport >> initialize [

	super initialize.
	clientScopeId := UUID new asString
]

{ #category : 'sending' }
MCPLoopbackTransport >> sendJson: aJsonString headers: aHeadersDictionary [

	| reqHeaders outcome respHeaders |
	reqHeaders := OrderedDictionary new.
	aHeadersDictionary ifNotNil: [
		aHeadersDictionary keysAndValuesDo: [ :k :v |
			reqHeaders at: k asString put: v asString ] ].
	(reqHeaders keys anySatisfy: [ :k | k asString asLowercase = 'x-mcp-client-scope' ])
		ifFalse: [ reqHeaders at: 'X-Mcp-Client-Scope' put: self clientScopeId ].
	(sessionId notNil and: [ (reqHeaders includesKey: 'Mcp-Session-Id') not ]) ifTrue: [
		reqHeaders at: 'Mcp-Session-Id' put: sessionId ].
	(authToken notNil and: [ (reqHeaders includesKey: 'Authorization') not ]) ifTrue: [
		reqHeaders at: 'Authorization' put: 'Bearer ' , authToken ].
	outcome := server handleHttpJsonBody: aJsonString headers: reqHeaders.
	respHeaders := outcome at: #headers ifAbsent: [ OrderedDictionary new ].
	(respHeaders at: 'Mcp-Session-Id' ifAbsent: [ nil ]) ifNotNil: [ :sid |
		sessionId := sid ].
	^ outcome at: #body ifAbsent: [ nil ]
]

{ #category : 'accessing' }
MCPLoopbackTransport >> server [

	^ server
]

{ #category : 'accessing' }
MCPLoopbackTransport >> server: anMCPServer [

	server := anMCPServer
]

{ #category : 'accessing' }
MCPLoopbackTransport >> sessionId [

	^ sessionId
]
