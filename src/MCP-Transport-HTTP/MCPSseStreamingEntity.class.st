"
I am a Zinc streaming entity for Server-Sent Events (`text/event-stream`), emitting queued `data: <json>\n\n` frames and periodic `: keep-alive\n\n` comment heartbeats that promptly detect client socket disconnects.
"
Class {
	#name : 'MCPSseStreamingEntity',
	#superclass : 'ZnStreamingEntity',
	#instVars : [
		'queue',
		'signal',
		'mutex',
		'closed',
		'heartbeatMilliseconds',
		'onCloseBlock'
	],
	#category : 'MCP-Transport-HTTP',
	#package : 'MCP-Transport-HTTP'
}

{ #category : 'lifecycle' }
MCPSseStreamingEntity >> closeStream [

	| alreadyClosed |
	alreadyClosed := false.
	mutex critical: [
		alreadyClosed := closed.
		closed := true ].
	signal signal.
	(alreadyClosed not and: [ onCloseBlock notNil ]) ifTrue: [
		[ onCloseBlock value ] on: Error do: [ ] ]
]

{ #category : 'accessing' }
MCPSseStreamingEntity >> heartbeatMilliseconds [

	^ heartbeatMilliseconds
]

{ #category : 'accessing' }
MCPSseStreamingEntity >> heartbeatMilliseconds: anInteger [

	heartbeatMilliseconds := anInteger
]

{ #category : 'initialization' }
MCPSseStreamingEntity >> initialize [

	super initialize.
	self contentType: (ZnMimeType main: 'text' sub: 'event-stream').
	queue := OrderedCollection new.
	signal := Semaphore new.
	mutex := Semaphore forMutualExclusion.
	closed := false.
	heartbeatMilliseconds := 15000
]

{ #category : 'testing' }
MCPSseStreamingEntity >> isClosed [

	^ mutex critical: [ closed == true ]
]

{ #category : 'accessing' }
MCPSseStreamingEntity >> onClose: aBlock [

	onCloseBlock := aBlock
]

{ #category : 'streaming' }
MCPSseStreamingEntity >> pushEventType: eventNameOrNil data: aJsonString [

	| frame |
	self isClosed ifTrue: [ ^ false ].
	frame := String streamContents: [ :s |
		         eventNameOrNil ifNotNil: [
			         s
				         nextPutAll: 'event: ';
				         nextPutAll: eventNameOrNil asString;
				         lf ].
		         aJsonString linesDo: [ :line |
			         s
				         nextPutAll: 'data: ';
				         nextPutAll: line;
				         lf ].
		         s lf ].
	mutex critical: [ queue add: frame utf8Encoded ].
	signal signal.
	^ true
]

{ #category : 'writing' }
MCPSseStreamingEntity >> writeOn: outputStream [
	"Flush an initial SSE comment immediately so HTTP 200 + text/event-stream headers are delivered to the client without waiting for the first event or heartbeat."

	| nextBytes |
	[
		outputStream nextPutAll: (': connected' , String lf , String lf) utf8Encoded.
		outputStream flush.
		[ self isClosed ] whileFalse: [
			nextBytes := mutex critical: [
				             queue isEmpty
					             ifTrue: [ nil ]
					             ifFalse: [ queue removeFirst ] ].
			nextBytes
				ifNotNil: [
					outputStream nextPutAll: nextBytes.
					outputStream flush ]
				ifNil: [
					| timedOut |
					timedOut := signal waitTimeoutMilliseconds: heartbeatMilliseconds.
					(timedOut and: [ self isClosed not ]) ifTrue: [
						outputStream nextPutAll: (': keep-alive' , String lf , String lf) utf8Encoded.
						outputStream flush ] ] ] ]
		on: Error
		do: [ :ex | self closeStream ]
]
