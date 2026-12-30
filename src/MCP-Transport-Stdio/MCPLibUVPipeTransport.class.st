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
		'ioMutex',
		'timeoutMilliseconds',
		'connectionGeneration'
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

	| oldHandle loopClass |
	oldHandle := nil.
	mutex critical: [
		oldHandle := handleId.
		handleId ifNotNil: [
			connectionGeneration := (connectionGeneration ifNil: [ 0 ]) + 1 ].
		handleId := nil.
		pendingBuffer := #[  ].
		lineQueue removeAll.
		lineSemaphore := Semaphore new ].
	oldHandle ifNil: [ ^ self ].
	loopClass := Smalltalk globals at: #LibUVLoop ifAbsent: [ nil ].
	loopClass ifNotNil: [
		[ loopClass default closeHandle: oldHandle ] on: Error do: [ ] ]
]

{ #category : 'testing' }
MCPLibUVPipeTransport >> connectionGeneration [

	^ connectionGeneration ifNil: [ connectionGeneration := 0 ]
]

{ #category : 'private' }
MCPLibUVPipeTransport >> ensureConnected [

	| loopClass connectedSema timedOut completedNormally |
	handleId ifNotNil: [ ^ self ].
	loopClass := Smalltalk globals at: #LibUVLoop ifAbsent: [
		             MCPError signalInternalError: 'LibUVLoop (libuv.st) is not loaded.' ].
	connectedSema := Semaphore new.
	completedNormally := false.
	[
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
		timedOut := connectedSema waitTimeoutMilliseconds: timeoutMilliseconds.
		timedOut ifTrue: [
			self close.
			MCPError signalInternalError: 'Timed out connecting LibUV pipe: ' , pipePath ].
		completedNormally := true ]
		ifCurtailed: [
			completedNormally ifFalse: [ [ self close ] on: Error do: [ ] ] ]
]

{ #category : 'private' }
MCPLibUVPipeTransport >> handleIncomingBytes: aByteArray [

	mutex critical: [
		| lfIndex |
		handleId ifNil: [ ^ self ].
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
	ioMutex := Semaphore forMutualExclusion.
	timeoutMilliseconds := 65000.
	connectionGeneration := 0
]

{ #category : 'testing' }
MCPLibUVPipeTransport >> isConnected [

	^ handleId notNil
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
	ioMutex ifNil: [ ioMutex := Semaphore forMutualExclusion ].
	(aPayloadDictionary includesKey: 'id') ifFalse: [
		| completedNormally |
		^ ioMutex critical: [
			  completedNormally := false.
			  [
				  self writeFrameDictionary: aPayloadDictionary.
				  completedNormally := true ]
				  ifCurtailed: [
					  completedNormally ifFalse: [ [ self close ] on: Error do: [ ] ] ].
			  nil ] ].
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

	| completedNormally responseDict deadline activeSema remainingMs line decoded |
	ioMutex ifNil: [ ioMutex := Semaphore forMutualExclusion ].
	^ ioMutex critical: [
		  completedNormally := false.
		  responseDict := nil.
		  [
			  self writeFrameDictionary: aPayloadDictionary.
			  deadline := Time millisecondClockValue + timeoutMilliseconds.
			  [ responseDict isNil ] whileTrue: [
				  remainingMs := deadline - Time millisecondClockValue.
				  remainingMs <= 0 ifTrue: [
					  self close.
					  MCPError signalInternalError:
						  'Timed out awaiting response on LibUV pipe ' , pipePath ].
				  activeSema := mutex critical: [ lineSemaphore ].
				  (activeSema waitTimeoutMilliseconds: remainingMs) ifTrue: [
					  self close.
					  MCPError signalInternalError:
						  'Timed out awaiting response on LibUV pipe ' , pipePath ].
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
										  responseDict := decoded ] ] ] ] ] ].
			  completedNormally := true ]
			  ifCurtailed: [
				  completedNormally ifFalse: [ [ self close ] on: Error do: [ ] ] ].
		  responseDict ]
]

{ #category : 'accessing' }
MCPLibUVPipeTransport >> timeoutMilliseconds [

	^ timeoutMilliseconds
]

{ #category : 'accessing' }
MCPLibUVPipeTransport >> timeoutMilliseconds: anInteger [

	timeoutMilliseconds := anInteger
]

{ #category : 'private' }
MCPLibUVPipeTransport >> writeFrameDictionary: aPayloadDictionary [

	| loopClass rawJson |
	self ensureConnected.
	loopClass := Smalltalk globals at: #LibUVLoop.
	rawJson := self jsonCodec encode: aPayloadDictionary.
	loopClass default pipeWrite: handleId bytes: (rawJson , String lf) utf8Encoded
]
