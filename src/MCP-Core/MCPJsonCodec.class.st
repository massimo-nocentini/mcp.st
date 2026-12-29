"
I encode and decode strict RFC 8259 JSON for `mcp.st`, preferring `SimdJSONReader`/`SimdJSONWriter` (`simdjson.st` / `SimdJSONPlugin`) when available in Batteries images and falling back to built-in `STONJSONReader`/`STONJSON` on stock Pharo 12–15.

Unlike `fromString:` convenience methods that silently ignore trailing tokens (`{""a"":1} garbage`), `decode:` enforces end-of-input validation and signals `-32700` (`MCPError signalParseError:`) on any trailing non-whitespace bytes.
"
Class {
	#name : 'MCPJsonCodec',
	#superclass : 'Object',
	#classInstVars : [
		'simdJsonHidden'
	],
	#category : 'MCP-Core-Codec',
	#package : 'MCP-Core',
	#tag : 'Codec'
}

{ #category : 'instance creation' }
MCPJsonCodec class >> default [

	^ self new
]

{ #category : 'testing' }
MCPJsonCodec class >> isSimdJsonAvailable [

	| readerClass writerClass |
	self simdJsonHidden ifTrue: [ ^ false ].
	readerClass := Smalltalk globals at: #SimdJSONReader ifAbsent: [ ^ false ].
	writerClass := Smalltalk globals at: #SimdJSONWriter ifAbsent: [ ^ false ].
	writerClass ifNil: [ ^ false ].
	^ [ readerClass backend notNil ]
		  on: Error
		  do: [ false ]
]

{ #category : 'testing' }
MCPJsonCodec class >> simdJsonHidden [

	^ simdJsonHidden == true
]

{ #category : 'testing' }
MCPJsonCodec class >> simdJsonHidden: aBoolean [

	simdJsonHidden := aBoolean == true
]

{ #category : 'decoding' }
MCPJsonCodec >> decode: aJsonString [

	| trimmed |
	(aJsonString isNil or: [ aJsonString isString not ]) ifTrue: [
		MCPError signalParseError: 'JSON payload must be a String.' ].
	trimmed := aJsonString trimBoth.
	trimmed isEmpty ifTrue: [
		MCPError signalParseError: 'Cannot decode empty JSON payload.' ].
	self class isSimdJsonAvailable ifTrue: [ ^ self decodeWithSimdJson: trimmed ].
	^ self decodeWithStonJson: trimmed
]

{ #category : 'private' }
MCPJsonCodec >> decodeWithSimdJson: aJsonString [

	| readerClass reader value |
	readerClass := Smalltalk globals at: #SimdJSONReader.
	^ [
		  reader := readerClass on: aJsonString readStream.
		  value := reader next.
		  reader failIfNotAtEnd.
		  value ]
		  on: Error
		  do: [ :ex |
			  (ex isKindOf: MCPError) ifTrue: [ ex pass ].
			  MCPError signalParseError: 'Invalid JSON payload: ' , ex messageText ]
]

{ #category : 'private' }
MCPJsonCodec >> decodeWithStonJson: aJsonString [

	^ MCPStrictJsonReader fromString: aJsonString
]

{ #category : 'encoding' }
MCPJsonCodec >> encode: anObject [

	| writerClass |
	self class isSimdJsonAvailable ifTrue: [
		writerClass := Smalltalk globals at: #SimdJSONWriter.
		^ [ writerClass toString: anObject ]
			  on: Error
			  do: [ :ex |
				  MCPError signalInternalError: 'Failed to encode JSON payload: ' , ex messageText ] ].
	^ [ STONJSON toString: anObject ]
		  on: Error
		  do: [ :ex |
			  MCPError signalInternalError: 'Failed to encode JSON payload: ' , ex messageText ]
]
