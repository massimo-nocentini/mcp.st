Class {
	#name : 'MCPJsonAndWireTest',
	#superclass : 'TestCase',
	#category : 'MCP-Tests',
	#package : 'MCP-Tests'
}

{ #category : 'running' }
MCPJsonAndWireTest >> tearDown [

	MCPJsonCodec simdJsonHidden: false.
	super tearDown
]

{ #category : 'tests' }
MCPJsonAndWireTest >> testJsonRpcNotificationVsNullIdAndIdTypePreservation [

	| notif nullIdReq intReq strReq |
	notif := MCPJsonRpcMessage fromDictionary: (OrderedDictionary new
			          at: 'jsonrpc' put: '2.0';
			          at: 'method' put: 'notifications/initialized';
			          yourself).
	self assert: notif isNotification.
	self deny: notif isRequest.
	self deny: notif hasId.

	"Explicit null id is NOT a notification"
	nullIdReq := MCPJsonRpcMessage fromDictionary: (OrderedDictionary new
			              at: 'jsonrpc' put: '2.0';
			              at: 'id' put: nil;
			              at: 'method' put: 'ping';
			              yourself).
	self deny: nullIdReq isNotification.
	self assert: nullIdReq isRequest.
	self assert: nullIdReq hasId.
	self assert: nullIdReq id isNil.

	intReq := MCPJsonRpcMessage fromDictionary: (OrderedDictionary new
			           at: 'jsonrpc' put: '2.0';
			           at: 'id' put: 42;
			           at: 'method' put: 'ping';
			           yourself).
	self assert: intReq id equals: 42.
	self assert: intReq id isInteger.

	strReq := MCPJsonRpcMessage fromDictionary: (OrderedDictionary new
			           at: 'jsonrpc' put: '2.0';
			           at: 'id' put: 'req-abc';
			           at: 'method' put: 'ping';
			           yourself).
	self assert: strReq id equals: 'req-abc'.
	self assert: strReq id isString.

	"Boolean or fractional float ids are rejected with -32600"
	self
		should: [
			MCPJsonRpcMessage fromDictionary: (OrderedDictionary new
					 at: 'jsonrpc' put: '2.0';
					 at: 'id' put: true;
					 at: 'method' put: 'ping';
					 yourself) ]
		raise: MCPError
]

{ #category : 'tests' }
MCPJsonAndWireTest >> testStrictJsonCodecRejectsStonObjectsAndTrailingGarbageInBothBackends [

	| codec |
	codec := MCPJsonCodec new.
	#( false true ) do: [ :hideSimd |
		| decoded |
		MCPJsonCodec simdJsonHidden: hideSimd.
		decoded := codec decode: '{"name":"pharo","items":[1,true,null,"ok\nline"],"exps":[1.5e+3,1E5,1e+20,1.5E-3,-2.5E+2]}'.
		self assert: (decoded at: 'name') equals: 'pharo'.
		self assert: (decoded at: 'items') equals: { 1. true. nil. 'ok' , String lf , 'line' }.
		self assert: (((decoded at: 'exps') at: 1) - 1500.0) abs < 1.0e-9.
		self assert: (((decoded at: 'exps') at: 2) - 100000.0) abs < 1.0e-6.
		self assert: (((decoded at: 'exps') at: 3) - 1.0e20) abs < 1.0e8.
		self assert: (((decoded at: 'exps') at: 4) - 0.0015) abs < 1.0e-12.
		self assert: (((decoded at: 'exps') at: 5) - -250.0) abs < 1.0e-9.

		#( '' 'Object{}' 'Point[1,2]' '{"a":Time["10:00:00"]}' '[1,@1]' '#sym' '''single''' '01' '1.' '1e400' '{"a":1} garbage' )
			do: [ :bad |
				[
					codec decode: bad.
					self fail: 'Expected parse error for: ' , bad ]
					on: MCPError
					do: [ :err | self assert: err code equals: -32700 ] ].
		[
			codec decode: '1' , (Character value: 16r0661) asString.
			self fail: 'Expected parse error for Unicode digit' ]
			on: MCPError
			do: [ :err | self assert: err code equals: -32700 ] ]
]

{ #category : 'tests' }
MCPJsonAndWireTest >> testUriTemplateMatchingAndGeminiToolDeclarationBridge [

	| tpl match tool decl jsonSchemaDecl |
	tpl := MCPResourceTemplate
		       uriTemplate: 'pharo://class/{name}'
		       name: 'Class'
		       mimeType: 'application/json'
		       readBlock: [ :b | b at: 'name' ].
	match := tpl matchUri: 'pharo://class/OrderedCollection'.
	self assert: match notNil.
	self assert: (match at: 'name') equals: 'OrderedCollection'.
	self assert: (tpl matchUri: 'pharo://class/A/B') isNil.
	self assert: (tpl matchUri: 'pharo://other/Foo') isNil.

	tool := MCPTool
		        named: 'echo'
		        description: 'Echo input'
		        handler: [ :args | args at: 'msg' ].
	decl := tool asGeminiFunctionDeclaration.
	self assert: (decl at: 'name') equals: 'echo'.
	self assert: ((decl at: 'parameters') at: 'type') equals: 'object'.

	jsonSchemaDecl := tool asGeminiJsonSchemaFunctionDeclaration.
	self assert: (jsonSchemaDecl at: 'name') equals: 'echo'.
	self assert: (jsonSchemaDecl at: 'description') equals: 'Echo input'.
	self deny: (jsonSchemaDecl includesKey: 'parameters').
	self assert: ((jsonSchemaDecl at: 'parametersJsonSchema') at: 'type') equals: 'object'
]
