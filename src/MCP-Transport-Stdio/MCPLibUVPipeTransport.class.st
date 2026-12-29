"
I connect an `MCPClient` over a Unix domain socket or Windows named pipe via `LibUVPlugin` (`LibUVLoop`), dynamically resolved from `Smalltalk globals` so `MCP-Transport-Stdio` loads cleanly even without `libuv.st`.
"
Class {
	#name : 'MCPLibUVPipeTransport',
	#superclass : 'MCPClientTransport',
	#instVars : [
		'pipePath',
		'handleId',
		'lineQueue',
		'lineSemaphore',
		'pendingBuffer',
		'mutex',
		'timeoutMilliseconds'
	],
	#category : 'MCP-Transport-Stdio',
	#package : 'MCP-Transport-Stdio'
}

{ #category : 'testing' }
MCPLibUVPipeTransport class >> isAvailable [

	| cls |
	cls := Smalltalk globals at: #LibUVLoop ifAbsent: [ ^ false ].
	^ [ cls info notNil ] on: Error do: [ false ]
]

{ #category : 'instance creation' }
MCPLibUVPipeTransport class >> pipePath: aPathString [

	^ self new
		  pipePath: aPathString;
		  yourself
]

{ #category : 'lifecycle' }
MCPLibUVPipeTransport >> close [

	| loopClass |
	handleId ifNil: [ ^ self ].
	loopClass := Smalltalk globals at: #LibUVLoop ifAbsent: [ nil ].
	loopClass ifNotNil: [
		[ loopClass default closeHandle: handleId ] on: Error do: [ ] ].
	handleId := nil
]

{ #category : 'private' }
MCPLibUVPipeTransport >> ensureConnected [

	| loopClass connectedSema |
	handleId ifNotNil: [ ^ self ].
	loopClass := Smalltalk globals at: #LibUVLoop ifAbsent: [
		             MCPError signalInternalError: 'LibUVLoop (libuv.st) is not loaded.' ].
	connectedSema := Semaphore new.
	handleId := loopClass default
		            pipeConnect: pipePath
		            onEvent: [ :ev |
			            | kind status payload |
			            kind := ev second.
			            status := ev third.
			            payload := ev fifth.
			            kind = 10 ifTrue: [ connectedSema signal ]. "UVP_EV_PIPE_CONNECT"
			            (kind = 3 and: [ status > 0 and: [ payload notNil ] ]) ifTrue: [
				            self handleIncomingBytes: payload ] ].
	(connectedSema waitTimeoutMilliseconds: timeoutMilliseconds) ifTrue: [
		self close.
		MCPError signalInternalError: 'Timed out connecting LibUV pipe: ' , pipePath ]
]

{ #category : 'private' }
MCPLibUVPipeTransport >> handleIncomingBytes: aByteArray [

	mutex critical: [
		| lfIndex |
		pendingBuffer := pendingBuffer , aByteArray.
		[ (lfIndex := pendingBuffer indexOf: 10) > 0 ] whileTrue: [
			| lineBytes lineStr |
			lineBytes := lfIndex > 1
				             ifTrue: [ pendingBuffer copyFrom: 1 to: lfIndex - 1 ]
				             ifFalse: [ #[  ] ].
			(lineBytes notEmpty and: [ lineBytes last = 13 ]) ifTrue: [
				lineBytes := lineBytes allButLast ].
			pendingBuffer := lfIndex < pendingBuffer size
				                 ifTrue: [ pendingBuffer copyFrom: lfIndex + 1 to: pendingBuffer size ]
				                 ifFalse: [ #[  ] ].
			lineStr := [ lineBytes utf8Decoded trimBoth ] on: Error do: [ '' ].
			lineStr notEmpty ifTrue: [
				lineQueue add: lineStr.
				lineSemaphore signal ] ] ]
]

{ #category : 'initialization' }
MCPLibUVPipeTransport >> initialize [

	super initialize.
	lineQueue := OrderedCollection new.
	lineSemaphore := Semaphore new.
	pendingBuffer := #[  ].
	mutex := Semaphore forMutualExclusion.
	timeoutMilliseconds := 10000
]

{ #category : 'accessing' }
MCPLibUVPipeTransport >> pipePath [

	^ pipePath
]

{ #category : 'accessing' }
MCPLibUVPipeTransport >> pipePath: aString [

	pipePath := aString
]

{ #category : 'sending' }
MCPLibUVPipeTransport >> sendDictionary: aPayloadDictionary headers: aHeadersDictionary [

	| expectedId |
	expectedId := aPayloadDictionary at: 'id' ifAbsent: [ nil ].
	(aPayloadDictionary includesKey: 'id') ifFalse: [
		self writeFrameDictionary: aPayloadDictionary.
		^ nil ].
	^ self
		  sendRequestDictionary: aPayloadDictionary
		  expectedId: expectedId
		  headers: aHeadersDictionary
]

{ #category : 'sending' }
MCPLibUVPipeTransport >> sendJson: aJsonString headers: aHeadersDictionary [

	| decoded |
	decoded := self jsonCodec decode: aJsonString.
	^ (self sendDictionary: decoded headers: aHeadersDictionary)
		  ifNotNil: [ :resp | self jsonCodec encode: resp ]
]

{ #category : 'private' }
MCPLibUVPipeTransport >> handleServerRequest: requestDict [

	| reqId method reply |
	reqId := requestDict at: 'id' ifAbsent: [ nil ].
	method := requestDict at: 'method' ifAbsent: [ '' ].
	reply := method = 'ping'
		         ifTrue: [ MCPJsonRpcMessage resultResponseForId: reqId result: OrderedDictionary new ]
		         ifFalse: [
			         MCPJsonRpcMessage
				         errorResponseForId: reqId
				         code: -32601
				         message: 'Client does not implement method: ' , method asString
				         data: nil ].
	[ self writeFrameDictionary: reply ] on: Error do: [ ]
]

{ #category : 'sending' }
MCPLibUVPipeTransport >> sendRequestDictionary: aPayloadDictionary expectedId: expectedId headers: aHeadersDictionary [

	| deadline remainingMs line decoded |
	self writeFrameDictionary: aPayloadDictionary.
	deadline := Time millisecondClockValue + timeoutMilliseconds.
	[
		remainingMs := deadline - Time millisecondClockValue.
		remainingMs <= 0 ifTrue: [
			MCPError signalInternalError: 'Timed out awaiting response on LibUV pipe ' , pipePath ].
		(lineSemaphore waitTimeoutMilliseconds: remainingMs) ifTrue: [
			MCPError signalInternalError: 'Timed out awaiting response on LibUV pipe ' , pipePath ].
		line := mutex critical: [
			        lineQueue isEmpty
				        ifTrue: [ nil ]
				        ifFalse: [ lineQueue removeFirst ] ].
		line ifNotNil: [
			decoded := self jsonCodec decode: line.
			decoded isDictionary ifTrue: [
				(decoded includesKey: 'method')
					ifTrue: [
						(decoded includesKey: 'id')
							ifTrue: [ self handleServerRequest: decoded ]
							ifFalse: [ self handleServerNotification: decoded ] ]
					ifFalse: [
						(decoded includesKey: 'id') ifTrue: [
							| respId |
							respId := decoded at: 'id'.
							(respId = expectedId or: [
								 respId isNil and: [ decoded includesKey: 'error' ] ]) ifTrue: [
								^ decoded ] ] ] ] ] ] repeat
]

{ #category : 'private' }
MCPLibUVPipeTransport >> writeFrameDictionary: aPayloadDictionary [

	| loopClass rawJson |
	self ensureConnected.
	loopClass := Smalltalk globals at: #LibUVLoop.
	rawJson := self jsonCodec encode: aPayloadDictionary.
	loopClass default pipeWrite: handleId bytes: (rawJson , String lf) utf8Encoded
]
