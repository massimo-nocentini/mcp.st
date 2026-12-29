"
I represent a parameterized MCP Resource Template (`uriTemplate` such as `'pharo://class/{name}'`, matching concrete URIs and extracting `{var}` bindings into a Dictionary for `readBlock`).
"
Class {
	#name : 'MCPResourceTemplate',
	#superclass : 'Object',
	#instVars : [
		'uriTemplate',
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
MCPResourceTemplate class >> uriTemplate: aTemplateString name: aNameString mimeType: aMimeString readBlock: aBlock [

	^ self new
		  uriTemplate: aTemplateString;
		  name: aNameString;
		  mimeType: aMimeString;
		  readBlock: aBlock;
		  yourself
]

{ #category : 'converting' }
MCPResourceTemplate >> asMcpDictionary [

	| dict |
	dict := OrderedDictionary new.
	dict at: 'uriTemplate' put: uriTemplate.
	dict at: 'name' put: (name ifNil: [ uriTemplate ]).
	description ifNotNil: [ dict at: 'description' put: description ].
	mimeType ifNotNil: [ dict at: 'mimeType' put: mimeType ].
	^ dict
]

{ #category : 'accessing' }
MCPResourceTemplate >> description [

	^ description
]

{ #category : 'accessing' }
MCPResourceTemplate >> description: aString [

	description := aString
]

{ #category : 'matching' }
MCPResourceTemplate >> matchUri: aUriString [
	"Match simple `{param}` path/URI segments and answer an OrderedDictionary of decoded bindings, or nil if `aUriString` does not match `uriTemplate`."

	| tplPos uriPos bindings openIdx closeIdx literal varName nextLiteral nextIdx rawVal |
	tplPos := 1.
	uriPos := 1.
	bindings := OrderedDictionary new.
	[ tplPos <= uriTemplate size ] whileTrue: [
		openIdx := uriTemplate indexOf: ${ startingAt: tplPos.
		openIdx = 0 ifTrue: [
			literal := uriTemplate copyFrom: tplPos to: uriTemplate size.
			^ (aUriString copyFrom: uriPos to: aUriString size) = literal
				  ifTrue: [ bindings ]
				  ifFalse: [ nil ] ].
		openIdx > tplPos ifTrue: [
			literal := uriTemplate copyFrom: tplPos to: openIdx - 1.
			((uriPos + literal size - 1 <= aUriString size) and: [
				 (aUriString copyFrom: uriPos to: uriPos + literal size - 1) = literal ])
				ifFalse: [ ^ nil ].
			uriPos := uriPos + literal size ].
		closeIdx := uriTemplate indexOf: $} startingAt: openIdx + 1.
		closeIdx = 0 ifTrue: [ ^ nil ].
		varName := uriTemplate copyFrom: openIdx + 1 to: closeIdx - 1.
		tplPos := closeIdx + 1.
		tplPos > uriTemplate size
			ifTrue: [
				rawVal := aUriString copyFrom: uriPos to: aUriString size.
				rawVal isEmpty ifTrue: [ ^ nil ].
				(rawVal includes: $/) ifTrue: [ ^ nil ].
				bindings at: varName put: (ZnPercentEncoder new decode: rawVal).
				uriPos := aUriString size + 1 ]
			ifFalse: [
				| nextOpen |
				nextOpen := uriTemplate indexOf: ${ startingAt: tplPos.
				nextLiteral := nextOpen = 0
					               ifTrue: [ uriTemplate copyFrom: tplPos to: uriTemplate size ]
					               ifFalse: [ uriTemplate copyFrom: tplPos to: nextOpen - 1 ].
				nextIdx := aUriString findString: nextLiteral startingAt: uriPos.
				nextIdx = 0 ifTrue: [ ^ nil ].
				rawVal := aUriString copyFrom: uriPos to: nextIdx - 1.
				(rawVal isEmpty or: [ rawVal includes: $/ ]) ifTrue: [ ^ nil ].
				bindings at: varName put: (ZnPercentEncoder new decode: rawVal).
				uriPos := nextIdx ] ].
	^ uriPos = (aUriString size + 1)
		  ifTrue: [ bindings ]
		  ifFalse: [ nil ]
]

{ #category : 'accessing' }
MCPResourceTemplate >> mimeType [

	^ mimeType ifNil: [ 'text/plain' ]
]

{ #category : 'accessing' }
MCPResourceTemplate >> mimeType: aString [

	mimeType := aString
]

{ #category : 'accessing' }
MCPResourceTemplate >> name [

	^ name
]

{ #category : 'accessing' }
MCPResourceTemplate >> name: aString [

	name := aString
]

{ #category : 'accessing' }
MCPResourceTemplate >> readBlock [

	^ readBlock
]

{ #category : 'accessing' }
MCPResourceTemplate >> readBlock: aBlock [

	readBlock := aBlock
]

{ #category : 'reading' }
MCPResourceTemplate >> readForUri: aUriString bindings: aBindingsDictionary [

	| value |
	value := readBlock cull: aBindingsDictionary cull: aUriString.
	value isDictionary ifTrue: [ ^ value ].
	^ OrderedDictionary new
		  at: 'uri' put: aUriString;
		  at: 'mimeType' put: self mimeType;
		  at: 'text' put: value asString;
		  yourself
]

{ #category : 'accessing' }
MCPResourceTemplate >> uriTemplate [

	^ uriTemplate
]

{ #category : 'accessing' }
MCPResourceTemplate >> uriTemplate: aString [

	uriTemplate := aString asString
]
