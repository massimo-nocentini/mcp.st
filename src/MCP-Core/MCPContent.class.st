"
I build standardized MCP content blocks (`text`, `image`, `audio`, `resource`) for tool results, resources, and prompts.
"
Class {
	#name : 'MCPContent',
	#superclass : 'Object',
	#category : 'MCP-Core-Model',
	#package : 'MCP-Core',
	#tag : 'Model'
}

{ #category : 'instance creation' }
MCPContent class >> imageBase64: aBase64String mimeType: aMimeString [

	^ OrderedDictionary new
		  at: 'type' put: 'image';
		  at: 'data' put: aBase64String;
		  at: 'mimeType' put: aMimeString;
		  yourself
]

{ #category : 'instance creation' }
MCPContent class >> pngBytes: aByteArray [

	^ self imageBase64: aByteArray base64Encoded mimeType: 'image/png'
]

{ #category : 'instance creation' }
MCPContent class >> resourceUri: aUriString text: aTextString mimeType: aMimeString [

	| inner |
	inner := OrderedDictionary new
		         at: 'uri' put: aUriString;
		         at: 'mimeType' put: aMimeString;
		         at: 'text' put: aTextString;
		         yourself.
	^ OrderedDictionary new
		  at: 'type' put: 'resource';
		  at: 'resource' put: inner;
		  yourself
]

{ #category : 'instance creation' }
MCPContent class >> text: aString [

	^ OrderedDictionary new
		  at: 'type' put: 'text';
		  at: 'text' put: aString asString;
		  yourself
]
