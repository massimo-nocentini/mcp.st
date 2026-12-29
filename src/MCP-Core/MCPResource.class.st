"
I represent a static MCP Resource (`uri`, `name`, `description`, `mimeType`, `readBlock`).
"
Class {
	#name : 'MCPResource',
	#superclass : 'Object',
	#instVars : [
		'uri',
		'name',
		'description',
		'mimeType',
		'readBlock'
	],
	#category : 'MCP-Core-Model',
	#package : 'MCP-Core',
	#tag : 'Model'
}

{ #category : 'instance creation' }
MCPResource class >> uri: aUriString name: aNameString mimeType: aMimeString readBlock: aBlock [

	^ self new
		  uri: aUriString;
		  name: aNameString;
		  mimeType: aMimeString;
		  readBlock: aBlock;
		  yourself
]

{ #category : 'converting' }
MCPResource >> asMcpDictionary [

	| dict |
	dict := OrderedDictionary new.
	dict at: 'uri' put: uri.
	dict at: 'name' put: (name ifNil: [ uri ]).
	description ifNotNil: [ dict at: 'description' put: description ].
	mimeType ifNotNil: [ dict at: 'mimeType' put: mimeType ].
	^ dict
]

{ #category : 'accessing' }
MCPResource >> description [

	^ description
]

{ #category : 'accessing' }
MCPResource >> description: aString [

	description := aString
]

{ #category : 'accessing' }
MCPResource >> mimeType [

	^ mimeType ifNil: [ 'text/plain' ]
]

{ #category : 'accessing' }
MCPResource >> mimeType: aString [

	mimeType := aString
]

{ #category : 'accessing' }
MCPResource >> name [

	^ name
]

{ #category : 'accessing' }
MCPResource >> name: aString [

	name := aString
]

{ #category : 'reading' }
MCPResource >> readContentDictionary [

	| value |
	value := readBlock cull: uri.
	value isDictionary ifTrue: [ ^ value ].
	^ OrderedDictionary new
		  at: 'uri' put: uri;
		  at: 'mimeType' put: self mimeType;
		  at: 'text' put: value asString;
		  yourself
]

{ #category : 'accessing' }
MCPResource >> readBlock [

	^ readBlock
]

{ #category : 'accessing' }
MCPResource >> readBlock: aBlock [

	readBlock := aBlock
]

{ #category : 'accessing' }
MCPResource >> uri [

	^ uri
]

{ #category : 'accessing' }
MCPResource >> uri: aUriString [

	uri := aUriString asString
]
