"
I represent an MCP Prompt template (`name`, `description`, `arguments`, and `handlerBlock`).
"
Class {
	#name : 'MCPPrompt',
	#superclass : 'Object',
	#instVars : [
		'name',
		'description',
		'arguments',
		'handlerBlock'
	],
	#category : 'MCP-Core-Model',
	#package : 'MCP-Core',
	#tag : 'Model'
}

{ #category : 'instance creation' }
MCPPrompt class >> named: aNameString description: aDescriptionString arguments: anArgArray handler: aBlock [

	^ self new
		  name: aNameString;
		  description: aDescriptionString;
		  arguments: anArgArray;
		  handlerBlock: aBlock;
		  yourself
]

{ #category : 'accessing' }
MCPPrompt >> arguments [

	^ arguments ifNil: [ #(  ) ]
]

{ #category : 'accessing' }
MCPPrompt >> arguments: anArray [

	arguments := anArray
]

{ #category : 'converting' }
MCPPrompt >> asMcpDictionary [

	| dict |
	dict := OrderedDictionary new.
	dict at: 'name' put: name.
	description ifNotNil: [ dict at: 'description' put: description ].
	self arguments notEmpty ifTrue: [ dict at: 'arguments' put: self arguments ].
	^ dict
]

{ #category : 'accessing' }
MCPPrompt >> description [

	^ description
]

{ #category : 'accessing' }
MCPPrompt >> description: aString [

	description := aString
]

{ #category : 'accessing' }
MCPPrompt >> handlerBlock [

	^ handlerBlock
]

{ #category : 'accessing' }
MCPPrompt >> handlerBlock: aBlock [

	handlerBlock := aBlock
]

{ #category : 'accessing' }
MCPPrompt >> name [

	^ name
]

{ #category : 'accessing' }
MCPPrompt >> name: aString [

	name := aString asString
]
