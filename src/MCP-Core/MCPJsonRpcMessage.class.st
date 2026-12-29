"
I represent a validated JSON-RPC 2.0 message (`request`, `notification`, or `response`).
- Notifications are identified strictly by the absence of the `'id'` key (`hasId = false`), never by `id isNil` (`{""jsonrpc"":""2.0"",""id"":null,...}` has `hasId = true`).
- Request/response `id` values preserve their exact incoming Smalltalk type (`Integer`, `String`, or `nil`).
"
Class {
	#name : 'MCPJsonRpcMessage',
	#superclass : 'Object',
	#instVars : [
		'hasId',
		'id',
		'method',
		'params',
		'result',
		'errorObject',
		'rawDictionary'
	],
	#category : 'MCP-Core-Wire',
	#package : 'MCP-Core',
	#tag : 'Wire'
}

{ #category : 'building' }
MCPJsonRpcMessage class >> errorResponseForId: anId code: codeInteger message: messageString data: dataOrNil [

	| err dict |
	err := OrderedDictionary new
		       at: 'code' put: codeInteger;
		       at: 'message' put: messageString;
		       yourself.
	dataOrNil ifNotNil: [ err at: 'data' put: dataOrNil ].
	dict := OrderedDictionary new
		        at: 'jsonrpc' put: '2.0';
		        at: 'id' put: anId;
		        at: 'error' put: err;
		        yourself.
	^ dict
]

{ #category : 'parsing' }
MCPJsonRpcMessage class >> fromDictionary: aDictionary [

	| ver hasIdKey idVal hasMethod methodVal hasResult hasError paramsVal |
	(aDictionary isNil or: [ aDictionary isDictionary not ]) ifTrue: [
		MCPError signalInvalidRequest: 'JSON-RPC message must be a JSON object.' ].
	ver := aDictionary at: 'jsonrpc' ifAbsent: [ nil ].
	ver = '2.0' ifFalse: [
		MCPError signalInvalidRequest: 'JSON-RPC version must be ''2.0''.' ].
	hasIdKey := aDictionary includesKey: 'id'.
	idVal := hasIdKey ifTrue: [ aDictionary at: 'id' ] ifFalse: [ nil ].
	hasIdKey ifTrue: [
		(idVal isNil or: [ idVal isString or: [ idVal isInteger ] ]) ifFalse: [
			MCPError signalInvalidRequest:
				'JSON-RPC id must be a String, Integer, or null.' ] ].
	hasMethod := aDictionary includesKey: 'method'.
	methodVal := hasMethod ifTrue: [ aDictionary at: 'method' ] ifFalse: [ nil ].
	hasMethod ifTrue: [
		(methodVal isString and: [ methodVal notEmpty ]) ifFalse: [
			MCPError signalInvalidRequest: 'JSON-RPC method must be a non-empty String.' ] ].
	hasResult := aDictionary includesKey: 'result'.
	hasError := aDictionary includesKey: 'error'.
	(hasMethod and: [ hasResult or: [ hasError ] ]) ifTrue: [
		MCPError signalInvalidRequest: 'JSON-RPC message cannot carry both method and result/error.' ].
	(hasMethod not and: [ (hasResult or: [ hasError ]) not ]) ifTrue: [
		MCPError signalInvalidRequest: 'JSON-RPC message is missing method or result/error.' ].
	(hasResult and: [ hasError ]) ifTrue: [
		MCPError signalInvalidRequest: 'JSON-RPC response cannot carry both result and error.' ].
	((hasResult or: [ hasError ]) and: [ hasIdKey not ]) ifTrue: [
		MCPError signalInvalidRequest: 'JSON-RPC response must carry an id member.' ].
	paramsVal := aDictionary at: 'params' ifAbsent: [ nil ].
	(paramsVal notNil and: [
		 paramsVal isDictionary not and: [
			 (paramsVal isCollection and: [ paramsVal isString not ]) not ] ]) ifTrue: [
		MCPError signalInvalidRequest: 'JSON-RPC params must be a JSON object or array.' ].
	^ self new
		  hasId: hasIdKey;
		  id: idVal;
		  method: methodVal;
		  params: paramsVal;
		  result: (hasResult ifTrue: [ aDictionary at: 'result' ] ifFalse: [ nil ]);
		  errorObject: (hasError ifTrue: [ aDictionary at: 'error' ] ifFalse: [ nil ]);
		  rawDictionary: aDictionary;
		  yourself
]

{ #category : 'building' }
MCPJsonRpcMessage class >> notificationMethod: aMethodString params: aParamsDictOrNil [

	| dict |
	dict := OrderedDictionary new
		        at: 'jsonrpc' put: '2.0';
		        at: 'method' put: aMethodString;
		        yourself.
	aParamsDictOrNil ifNotNil: [ dict at: 'params' put: aParamsDictOrNil ].
	^ dict
]

{ #category : 'building' }
MCPJsonRpcMessage class >> requestId: anId method: aMethodString params: aParamsDictOrNil [

	| dict |
	dict := OrderedDictionary new
		        at: 'jsonrpc' put: '2.0';
		        at: 'id' put: anId;
		        at: 'method' put: aMethodString;
		        yourself.
	aParamsDictOrNil ifNotNil: [ dict at: 'params' put: aParamsDictOrNil ].
	^ dict
]

{ #category : 'building' }
MCPJsonRpcMessage class >> resultResponseForId: anId result: aResultObject [

	^ OrderedDictionary new
		  at: 'jsonrpc' put: '2.0';
		  at: 'id' put: anId;
		  at: 'result' put: aResultObject;
		  yourself
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> errorObject [

	^ errorObject
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> errorObject: aDictionaryOrNil [

	errorObject := aDictionaryOrNil
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> hasId [

	^ hasId == true
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> hasId: aBoolean [

	hasId := aBoolean == true
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> id [

	^ id
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> id: anObject [

	id := anObject
]

{ #category : 'testing' }
MCPJsonRpcMessage >> isErrorResponse [

	^ self isResponse and: [ errorObject notNil ]
]

{ #category : 'testing' }
MCPJsonRpcMessage >> isNotification [

	^ self hasId not and: [ method notNil ]
]

{ #category : 'testing' }
MCPJsonRpcMessage >> isRequest [

	^ self hasId and: [ method notNil ]
]

{ #category : 'testing' }
MCPJsonRpcMessage >> isResponse [

	^ self hasId and: [ method isNil ]
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> metaClientCapabilities [

	| meta |
	meta := self metaDictionary.
	(meta notNil and: [ meta isDictionary ]) ifFalse: [ ^ nil ].
	^ meta at: 'io.modelcontextprotocol/clientCapabilities' ifAbsent: [ nil ]
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> metaDictionary [

	(params notNil and: [ params isDictionary ]) ifFalse: [ ^ nil ].
	^ params at: '_meta' ifAbsent: [ nil ]
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> metaProtocolVersion [

	| meta |
	meta := self metaDictionary.
	(meta notNil and: [ meta isDictionary ]) ifFalse: [ ^ nil ].
	^ meta at: 'io.modelcontextprotocol/protocolVersion' ifAbsent: [ nil ]
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> method [

	^ method
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> method: aString [

	method := aString
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> params [

	^ params
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> params: anObject [

	params := anObject
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> paramsDictionary [

	params ifNil: [ ^ OrderedDictionary new ].
	params isDictionary ifFalse: [
		MCPError signalInvalidParams: 'Expected JSON object for params.' ].
	^ params
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> rawDictionary [

	^ rawDictionary
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> rawDictionary: aDictionary [

	rawDictionary := aDictionary
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> result [

	^ result
]

{ #category : 'accessing' }
MCPJsonRpcMessage >> result: anObject [

	result := anObject
]
