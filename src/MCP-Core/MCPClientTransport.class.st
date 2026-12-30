"
I am the abstract client-side transport interface used by `MCPClient`.
Subclasses implement `sendPayload:headers:` returning a response JSON String (or `nil` for notifications), and `close`.
"
Class {
	#name : 'MCPClientTransport',
	#superclass : 'Object',
	#instVars : [
		'jsonCodec',
		'notificationHandler'
	],
	#category : 'MCP-Core-Transport',
	#package : 'MCP-Core',
	#tag : 'Transport'
}

{ #category : 'lifecycle' }
MCPClientTransport >> close [
	"Subclasses release sockets, pipes, or child processes."
]

{ #category : 'testing' }
MCPClientTransport >> connectionGeneration [
	"Monotonic counter incremented whenever a stateful stream/subprocess transport closes so stateful legacy clients know to re-run initialize on respawn."

	^ 0
]

{ #category : 'notifications' }
MCPClientTransport >> handleServerNotification: aDictionary [

	notificationHandler ifNotNil: [
		[ notificationHandler cull: aDictionary ] on: Error do: [ ] ]
]

{ #category : 'accessing' }
MCPClientTransport >> jsonCodec [

	^ jsonCodec ifNil: [ jsonCodec := MCPJsonCodec default ]
]

{ #category : 'accessing' }
MCPClientTransport >> jsonCodec: anMCPJsonCodec [

	jsonCodec := anMCPJsonCodec
]

{ #category : 'accessing' }
MCPClientTransport >> notificationHandler [

	^ notificationHandler
]

{ #category : 'accessing' }
MCPClientTransport >> notificationHandler: aOneArgBlock [

	notificationHandler := aOneArgBlock
]

{ #category : 'sending' }
MCPClientTransport >> sendDictionary: aPayloadDictionary headers: aHeadersDictionary [

	| rawJson rawResponse |
	rawJson := self jsonCodec encode: aPayloadDictionary.
	rawResponse := self sendJson: rawJson headers: aHeadersDictionary.
	(rawResponse isNil or: [ rawResponse isEmpty ]) ifTrue: [ ^ nil ].
	^ self jsonCodec decode: rawResponse
]

{ #category : 'sending' }
MCPClientTransport >> sendJson: aJsonString headers: aHeadersDictionary [

	self subclassResponsibility
]

{ #category : 'sending' }
MCPClientTransport >> sendRequestDictionary: aPayloadDictionary expectedId: expectedId headers: aHeadersDictionary [

	^ self sendDictionary: aPayloadDictionary headers: aHeadersDictionary
]
