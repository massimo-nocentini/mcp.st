"
I describe an executable MCP Tool (`name`, `description`, JSON Schema `inputSchema`, optional `outputSchema`, `annotations`, `requiredProfile` in `#(#readOnly #development #full)`, `requiresUIThread`, and `handlerBlock`).
`asGeminiFunctionDeclaration` provides a zero-dependency dictionary bridge so `ai.st` can pass discovered MCP tools directly to Gemini function calling.
"
Class {
	#name : 'MCPTool',
	#superclass : 'Object',
	#instVars : [
		'name',
		'title',
		'description',
		'inputSchema',
		'outputSchema',
		'annotations',
		'requiredProfile',
		'requiresUIThread',
		'timeoutMilliseconds',
		'handlerBlock'
	],
	#category : 'MCP-Core-Model',
	#package : 'MCP-Core',
	#tag : 'Model'
}

{ #category : 'instance creation' }
MCPTool class >> emptyObjectSchema [

	^ OrderedDictionary new
		  at: 'type' put: 'object';
		  at: 'properties' put: OrderedDictionary new;
		  yourself
]

{ #category : 'instance creation' }
MCPTool class >> named: aNameString description: aDescriptionString handler: aBlock [

	^ self new
		  name: aNameString;
		  description: aDescriptionString;
		  handlerBlock: aBlock;
		  yourself
]

{ #category : 'accessing' }
MCPTool >> annotations [

	^ annotations
]

{ #category : 'accessing' }
MCPTool >> annotations: aDictionaryOrNil [

	annotations := aDictionaryOrNil
]

{ #category : 'converting' }
MCPTool >> asGeminiFunctionDeclaration [

	^ OrderedDictionary new
		  at: 'name' put: name;
		  at: 'description' put: (description ifNil: [ '' ]);
		  at: 'parameters' put: self inputSchema;
		  yourself
]

{ #category : 'converting' }
MCPTool >> asGeminiJsonSchemaFunctionDeclaration [

	^ OrderedDictionary new
		  at: 'name' put: name;
		  at: 'description' put: (description ifNil: [ '' ]);
		  at: 'parametersJsonSchema' put: self inputSchema;
		  yourself
]

{ #category : 'converting' }
MCPTool >> asMcpDictionary [

	| dict |
	dict := OrderedDictionary new.
	dict at: 'name' put: name.
	title ifNotNil: [ dict at: 'title' put: title ].
	dict at: 'description' put: (description ifNil: [ '' ]).
	dict at: 'inputSchema' put: self inputSchema.
	outputSchema ifNotNil: [ dict at: 'outputSchema' put: outputSchema ].
	annotations ifNotNil: [ dict at: 'annotations' put: annotations ].
	^ dict
]

{ #category : 'accessing' }
MCPTool >> description [

	^ description
]

{ #category : 'accessing' }
MCPTool >> description: aString [

	description := aString
]

{ #category : 'accessing' }
MCPTool >> handlerBlock [

	^ handlerBlock
]

{ #category : 'accessing' }
MCPTool >> handlerBlock: aBlock [

	handlerBlock := aBlock
]

{ #category : 'initialization' }
MCPTool >> initialize [

	super initialize.
	requiredProfile := #readOnly.
	requiresUIThread := false.
	timeoutMilliseconds := 15000.
	inputSchema := self class emptyObjectSchema
]

{ #category : 'accessing' }
MCPTool >> inputSchema [

	^ inputSchema ifNil: [ inputSchema := self class emptyObjectSchema ]
]

{ #category : 'accessing' }
MCPTool >> inputSchema: aDictionary [

	inputSchema := aDictionary
]

{ #category : 'accessing' }
MCPTool >> name [

	^ name
]

{ #category : 'accessing' }
MCPTool >> name: aString [

	name := aString asString
]

{ #category : 'accessing' }
MCPTool >> outputSchema [

	^ outputSchema
]

{ #category : 'accessing' }
MCPTool >> outputSchema: aDictionaryOrNil [

	outputSchema := aDictionaryOrNil
]

{ #category : 'printing' }
MCPTool >> printOn: aStream [

	super printOn: aStream.
	aStream
		nextPut: $(;
		print: name;
		nextPutAll: ' profile=';
		print: requiredProfile;
		nextPut: $)
]

{ #category : 'accessing' }
MCPTool >> requiredProfile [

	^ requiredProfile
]

{ #category : 'accessing' }
MCPTool >> requiredProfile: aProfileSymbol [

	requiredProfile := aProfileSymbol asSymbol
]

{ #category : 'accessing' }
MCPTool >> requiresUIThread [

	^ requiresUIThread == true
]

{ #category : 'accessing' }
MCPTool >> requiresUIThread: aBoolean [

	requiresUIThread := aBoolean == true
]

{ #category : 'accessing' }
MCPTool >> timeoutMilliseconds [

	^ timeoutMilliseconds
]

{ #category : 'accessing' }
MCPTool >> timeoutMilliseconds: anInteger [

	timeoutMilliseconds := anInteger
]

{ #category : 'accessing' }
MCPTool >> title [

	^ title
]

{ #category : 'accessing' }
MCPTool >> title: aString [

	title := aString
]
