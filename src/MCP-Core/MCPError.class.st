"
I represent a JSON-RPC 2.0 / Model Context Protocol error with a numeric `code`, optional structured `data`, and transport `httpStatusCode` (used by Streamable HTTP in both legacy 2025 and stateless 2026-07-28 modes).
"
Class {
	#name : 'MCPError',
	#superclass : 'Error',
	#instVars : [
		'code',
		'data',
		'httpStatusCode'
	],
	#category : 'MCP-Core-Errors',
	#package : 'MCP-Core',
	#tag : 'Errors'
}

{ #category : 'signaling' }
MCPError class >> signalCode: anInteger message: aString [

	^ self signalCode: anInteger message: aString httpStatus: 200 data: nil
]

{ #category : 'signaling' }
MCPError class >> signalCode: anInteger message: aString httpStatus: statusInteger [

	^ self signalCode: anInteger message: aString httpStatus: statusInteger data: nil
]

{ #category : 'signaling' }
MCPError class >> signalCode: anInteger message: aString httpStatus: statusInteger data: dataOrNil [

	^ (self new
		   code: anInteger;
		   messageText: aString;
		   httpStatusCode: statusInteger;
		   data: dataOrNil;
		   yourself) signal
]

{ #category : 'signaling - mcp 2026' }
MCPError class >> signalHeaderMismatch: aString [
	"2026-07-28 protocol header mismatch (-32020, HTTP 400)."

	^ self signalCode: -32020 message: aString httpStatus: 400
]

{ #category : 'signaling - jsonrpc' }
MCPError class >> signalInternalError: aString [

	^ self signalCode: -32603 message: aString httpStatus: 500
]

{ #category : 'signaling - jsonrpc' }
MCPError class >> signalInvalidParams: aString [

	^ self signalCode: -32602 message: aString httpStatus: 400
]

{ #category : 'signaling - jsonrpc' }
MCPError class >> signalInvalidRequest: aString [

	^ self signalCode: -32600 message: aString httpStatus: 400
]

{ #category : 'signaling - jsonrpc' }
MCPError class >> signalMethodNotFound: aString [

	^ self signalCode: -32601 message: aString httpStatus: 404
]

{ #category : 'signaling - mcp 2026' }
MCPError class >> signalMissingCapability: aString [
	"2026-07-28 missing capability (-32021, HTTP 400)."

	^ self signalCode: -32021 message: aString httpStatus: 400
]

{ #category : 'signaling - jsonrpc' }
MCPError class >> signalParseError: aString [

	^ self signalCode: -32700 message: aString httpStatus: 400
]

{ #category : 'signaling - mcp 2025' }
MCPError class >> signalResourceNotFound: aUriString [
	"Legacy 2025 JSON-RPC resource not found (-32002, HTTP 200 so HTTP 404 remains reserved for unknown endpoint / expired Mcp-Session-Id)."

	^ self
		  signalCode: -32002
		  message: 'Resource not found: ' , aUriString asString
		  httpStatus: 200
		  data: (OrderedDictionary new at: 'uri' put: aUriString asString; yourself)
]

{ #category : 'signaling - mcp 2026' }
MCPError class >> signalUnsupportedProtocolVersion: aVersionString [

	^ self
		  signalUnsupportedProtocolVersion: aVersionString
		  supported: #( '2026-07-28' )
]

{ #category : 'signaling - mcp 2026' }
MCPError class >> signalUnsupportedProtocolVersion: aVersionString supported: supportedVersionsArray [
	"2026-07-28 unsupported protocol version (-32022, HTTP 400) carrying data.requested and data.supported."

	^ self
		  signalCode: -32022
		  message: 'Unsupported MCP protocol version: ' , aVersionString asString
		  httpStatus: 400
		  data: (OrderedDictionary new
				   at: 'requested' put: aVersionString asString;
				   at: 'supported' put: supportedVersionsArray asArray;
				   yourself)
]

{ #category : 'converting' }
MCPError >> asJsonRpcErrorDictionary [

	| dict |
	dict := OrderedDictionary new.
	dict at: 'code' put: (code ifNil: [ -32603 ]).
	dict at: 'message' put: (messageText ifNil: [ 'MCP error' ]).
	data ifNotNil: [ dict at: 'data' put: data ].
	^ dict
]

{ #category : 'accessing' }
MCPError >> code [

	^ code ifNil: [ -32603 ]
]

{ #category : 'accessing' }
MCPError >> code: anInteger [

	code := anInteger
]

{ #category : 'accessing' }
MCPError >> data [

	^ data
]

{ #category : 'accessing' }
MCPError >> data: anObject [

	data := anObject
]

{ #category : 'accessing' }
MCPError >> httpStatusCode [

	^ httpStatusCode ifNil: [ 200 ]
]

{ #category : 'accessing' }
MCPError >> httpStatusCode: anInteger [

	httpStatusCode := anInteger
]
