"
I assemble and manage a live Pharo Smalltalk `MCPServer` pre-populated with Batteries-aware introspection, fuzzy search (`fzf.st`), SUnit testing, class/method editing, screenshot, and live evaluation/inspection tools, gated by `#readOnly` (default), `#development`, and `#full` capability profiles.

Trust model:
- `#readOnly` (default): side-effect-free package/class/method/reference inspection (`pharo_list_packages`, `pharo_search`, `pharo_get_class`, `pharo_get_method`, `pharo_references`). Does NOT expose `pharo_screenshot`, compilation, test execution, or evaluation.
- `#development` and `#full`: BOTH are authenticated code-execution profiles requiring Bearer token authorization over HTTP (`#development` allows compiling methods, running SUnit tests, defining classes, and taking Morphic screenshots; `#full` additionally enables free-form `pharo_eval` and `pharo_inspect` object handles).

Quickstart:
```smalltalk
MCPPharoServer startReadOnlyOnPort: 8099.
MCPPharoServer startDevelopmentOnPort: 8099. ""Auto-generates /dev/urandom Bearer token""
MCPPharoServer startStdio.                   ""Headless stdio server (dup/dup2 safe)""
```
"
Class {
	#name : 'MCPPharoServer',
	#superclass : 'Object',
	#classInstVars : [
		'currentHttpServer'
	],
	#category : 'MCP-Pharo-Tools',
	#package : 'MCP-Pharo-Tools'
}

{ #category : 'private - helpers' }
MCPPharoServer class >> captureScreenshotFormForTarget: aTargetString [

	| targetScope world sysWinClass candidate |
	targetScope := (aTargetString ifNil: [ 'world' ]) asString.
	(targetScope = 'world' or: [ targetScope = 'activeWindow' ]) ifFalse: [
		MCPError signalInvalidParams:
			'pharo_screenshot target must be ''world'' or ''activeWindow'', got: '
			, targetScope ].
	world := Smalltalk globals at: #World ifAbsent: [ nil ].
	sysWinClass := Smalltalk globals at: #SystemWindow ifAbsent: [ nil ].
	candidate := (targetScope = 'activeWindow' and: [
		              world notNil and: [ world respondsTo: #submorphs ] ])
		             ifTrue: [
			             [
				             world submorphs
					             detect: [ :m |
						             (sysWinClass notNil and: [ m isKindOf: sysWinClass ]) or: [
							             m class name asString includesSubstring: 'Window' ] ]
					             ifNone: [ world ] ]
				             on: Error
				             do: [ world ] ]
		             ifFalse: [ world ].
	(candidate notNil and: [
		 (candidate respondsTo: #imageForm) and: [
			 [ candidate extent > (0 @ 0) ] on: Error do: [ false ] ] ]) ifTrue: [
		([ candidate imageForm ] on: Error do: [ nil ]) ifNotNil: [ :f | ^ f ] ].
	(candidate ~~ world and: [
		 world notNil and: [
			 (world respondsTo: #imageForm) and: [
				 [ world extent > (0 @ 0) ] on: Error do: [ false ] ] ] ]) ifTrue: [
		([ world imageForm ] on: Error do: [ nil ]) ifNotNil: [ :f | ^ f ] ].
	^ (Form extent: 64 @ 32 depth: 32)
		  fillColor: Color darkGray;
		  yourself
]

{ #category : 'private - helpers' }
MCPPharoServer class >> compileErrorClasses [

	| set |
	set := ExceptionSet new.
	(Smalltalk globals at: #OCCodeError ifAbsent: [ nil ]) ifNotNil: [ :c | set add: c ].
	(Smalltalk globals at: #CodeError ifAbsent: [ nil ]) ifNotNil: [ :c | set add: c ].
	(Smalltalk globals at: #SyntaxErrorNotification ifAbsent: [ nil ]) ifNotNil: [ :c |
		set add: c ].
	set add: Error.
	^ set
]

{ #category : 'accessing' }
MCPPharoServer class >> currentHttpServer [

	^ currentHttpServer
]

{ #category : 'private - helpers' }
MCPPharoServer class >> describeClass: aClass [

	| meta dict protocols |
	meta := aClass instanceSide.
	protocols := OrderedDictionary new.
	(meta protocols asArray collect: [ :p |
		 (p respondsTo: #name) ifTrue: [ p name asString ] ifFalse: [ p asString ] ]) sorted
		do: [ :protName |
			| sels |
			sels := (meta selectorsInProtocol: protName asSymbol) asArray collect: #asString.
			protocols at: protName put: sels sorted ].
	dict := OrderedDictionary new.
	dict at: 'name' put: meta name asString.
	dict
		at: 'superclass'
		put: (meta superclass ifNotNil: [ :s | s name asString ]).
	dict
		at: 'package'
		put: ([ meta package name asString ] on: Error do: [ '' ]).
	dict at: 'instanceSlots' put: (meta instVarNames collect: #asString) asArray.
	dict at: 'classVariables' put: (meta classVarNames collect: #asString) asArray.
	dict at: 'classSlots' put: (meta classSide instVarNames collect: #asString) asArray.
	dict at: 'comment' put: ([ meta comment asString ] on: Error do: [ '' ]).
	dict at: 'protocols' put: protocols.
	dict
		at: 'classSelectors'
		put: ((meta classSide selectors collect: #asString) asArray sorted).
	^ dict
]

{ #category : 'private - helpers' }
MCPPharoServer class >> imageStatusDictionary [

	^ OrderedDictionary new
		  at: 'systemVersion' put: SystemVersion current version asString;
		  at: 'vmVersion' put: ([ Smalltalk vm version asString ] on: Error do: [ 'unknown' ]);
		  at: 'isHeadless'
		  put: ([
				   (Smalltalk respondsTo: #isInteractive)
					   ifTrue: [ Smalltalk isInteractive not ]
					   ifFalse: [ Smalltalk isHeadless ] ]
				   on: Error
				   do: [ false ]);
		  at: 'batteries'
		  put: (OrderedDictionary new
				   at: 'simdjson' put: MCPJsonCodec isSimdJsonAvailable;
				   at: 'sqlite'
				   put: ((Smalltalk globals includesKey: #SQLite) and: [
						    [
							    | p |
							    p := (Smalltalk globals at: #SQLite) memory.
							    [ p isOpen ] ensure: [ p close ] ]
							    on: Error
							    do: [ false ] ]);
				   at: 'fzf' put: (Smalltalk globals includesKey: #FzfMatcher);
				   at: 'treesitter' put: (Smalltalk globals includesKey: #TSParser);
				   at: 'lazy' put: (Smalltalk globals includesKey: #LazySequence);
				   at: 'llvm' put: (Smalltalk globals includesKey: #LLVMMatrix);
				   yourself);
		  yourself
]

{ #category : 'private - helpers' }
MCPPharoServer class >> mutatingToolAnnotations [

	^ OrderedDictionary new
		  at: 'readOnlyHint' put: false;
		  at: 'destructiveHint' put: true;
		  at: 'idempotentHint' put: false;
		  at: 'openWorldHint' put: false;
		  yourself
]

{ #category : 'private - helpers' }
MCPPharoServer class >> packageOrganizer [

	Smalltalk globals at: #RPackageOrganizer ifPresent: [ :cls |
		([ cls isDeprecated ] on: Error do: [ false ]) ifFalse: [ ^ cls default ] ].
	^ (Smalltalk globals at: #PackageOrganizer) default
]

{ #category : 'private - helpers' }
MCPPharoServer class >> readOnlyToolAnnotations [

	^ OrderedDictionary new
		  at: 'readOnlyHint' put: true;
		  at: 'destructiveHint' put: false;
		  at: 'idempotentHint' put: true;
		  at: 'openWorldHint' put: false;
		  yourself
]

{ #category : 'private - helpers' }
MCPPharoServer class >> screenshotToolAnnotations [

	^ OrderedDictionary new
		  at: 'readOnlyHint' put: true;
		  at: 'destructiveHint' put: false;
		  at: 'idempotentHint' put: true;
		  at: 'openWorldHint' put: false;
		  at: 'privacySensitiveHint' put: true;
		  yourself
]

{ #category : 'private - registration' }
MCPPharoServer class >> registerBuiltInPromptsOn: server [

	server addPrompt: (MCPPrompt
			 named: 'pharo_debug_test_failure'
			 description: 'Generate a focused Smalltalk debugging prompt for an SUnit test method.'
			 arguments: {
					 (OrderedDictionary new
						  at: 'name' put: 'className';
						  at: 'description' put: 'TestCase class name';
						  at: 'required' put: true;
						  yourself).
					 (OrderedDictionary new
						  at: 'name' put: 'selector';
						  at: 'description' put: 'Test method selector';
						  at: 'required' put: true;
						  yourself) }
			 handler: [ :args |
				 | clsName sel cls src |
				 clsName := (args at: 'className' ifAbsent: [ '' ]) asString.
				 sel := (args at: 'selector' ifAbsent: [ '' ]) asString.
				 cls := self resolveClassNamed: clsName classSide: false.
				 src := (cls notNil and: [ cls includesSelector: sel asSymbol ])
					        ifTrue: [ (cls >> sel asSymbol) sourceCode ]
					        ifFalse: [ '<method not found>' ].
				 'Diagnose SUnit test ' , clsName , '>>#' , sel , ':' , String lf , src ])
]

{ #category : 'private - registration' }
MCPPharoServer class >> registerBuiltInResourcesOn: server [

	server addResource: (MCPResource
			 uri: 'pharo://image/info'
			 name: 'Pharo Image & Batteries Info'
			 mimeType: 'application/json'
			 readBlock: [ server jsonCodec encode: self imageStatusDictionary ]).

	server addResource: (MCPResource
			 uri: 'pharo://packages'
			 name: 'Loaded Pharo Packages'
			 mimeType: 'application/json'
			 readBlock: [
				 | names |
				 names := self packageOrganizer packageNames asArray collect: #asString.
				 server jsonCodec encode: names sorted ]).

	server addResourceTemplate: (MCPResourceTemplate
			 uriTemplate: 'pharo://class/{name}'
			 name: 'Pharo Class Definition & Protocols'
			 mimeType: 'application/json'
			 readBlock: [ :bindings :uri |
				 | clsName cls |
				 clsName := bindings at: 'name'.
				 cls := self resolveClassNamed: clsName classSide: false.
				 cls ifNil: [ MCPError signalResourceNotFound: uri ].
				 OrderedDictionary new
					 at: 'uri' put: uri;
					 at: 'mimeType' put: 'application/json';
					 at: 'text' put: (server jsonCodec encode: (self describeClass: cls));
					 yourself ])
]

{ #category : 'private - registration' }
MCPPharoServer class >> registerDevelopmentToolsOn: server [

	server addTool: ((MCPTool
			  named: 'pharo_run_tests'
			  description: 'Run SUnit tests in-image by packageName or className (and optional selector) with zero VM cold-start.'
			  handler: [ :args |
				  self runTestsWithArguments: args codec: server jsonCodec ])
			 requiredProfile: #development;
			 timeoutMilliseconds: 60000;
			 annotations: self mutatingToolAnnotations;
			 inputSchema: (self
					  schemaProperties: {
							  ('packageName' -> #( 'string' 'Exact Pharo package name to run' )).
							  ('className' -> #( 'string' 'Single TestCase class name to run' )).
							  ('selector' -> #( 'string' 'Optional single test selector' )) }
					  required: #(  ));
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_compile_method'
			  description: 'Compile a Smalltalk method on an existing class using OpalCompiler (rejecting undeclared variables unless allowUndeclared is true).'
			  handler: [ :args |
				  | clsName isMeta protocol source allowUnd cls compiler compiledSel |
				  clsName := (args at: 'className' ifAbsent: [ '' ]) asString.
				  isMeta := (args at: 'classSide' ifAbsent: [ false ]) == true.
				  protocol := (args at: 'protocol' ifAbsent: [ 'as yet unclassified' ]) asString.
				  source := (args at: 'source' ifAbsent: [ '' ]) asString.
				  allowUnd := (args at: 'allowUndeclared' ifAbsent: [ false ]) == true.
				  cls := self resolveClassNamed: clsName classSide: isMeta.
				  cls ifNil: [ MCPError signalInvalidParams: 'Unknown class: ' , clsName ].
				  source isEmpty ifTrue: [
					  MCPError signalInvalidParams: 'Method source must not be empty.' ].
				  [
					  compiler := cls compiler
						              source: source;
						              permitUndeclared: allowUnd;
						              yourself.
					  compiler compile.
					  compiledSel := cls compile: source classified: protocol.
					  server jsonCodec encode: (OrderedDictionary new
							   at: 'status' put: 'compiled';
							   at: 'class' put: cls name asString;
							   at: 'selector' put: compiledSel asString;
							   at: 'protocol' put: protocol;
							   yourself) ]
					  on: self compileErrorClasses , Warning
					  do: [ :err |
						  ((err isKindOf: Warning) and: [ allowUnd ])
							  ifTrue: [ err resume ]
							  ifFalse: [
								  server toolFailureOutcomeMessage:
									  'Compilation failed: ' , err class name , ': '
									  , (err messageText ifNil: [ '' ]) ] ] ])
			 requiredProfile: #development;
			 annotations: self mutatingToolAnnotations;
			 inputSchema: (self
					  schemaProperties: {
							  ('className' -> #( 'string' 'Target class name' )).
							  ('source' -> #( 'string' 'Full Smalltalk method source code' )).
							  ('protocol' -> #( 'string' 'Method protocol/category' )).
							  ('classSide' -> #( 'boolean' 'Compile on class side when true' )).
							  ('allowUndeclared' -> #( 'boolean' 'Permit undeclared variables when true (default false)' )) }
					  required: #( 'className' 'source' ));
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_define_class'
			  description: 'Define or update a Pharo class via ShiftClassBuilder across Pharo 12–15, preserving existing layout (Variable/Weak/Byte), typed slots (WeakSlot), traits, sharedPools, superclass, and package tag when omitted.'
			  handler: [ :args |
				  | clsName existingCls hasSuper hasPkg hasTag hasSlots hasClassVars superName pkgName tagName superCls installed |
				  clsName := (args at: 'className' ifAbsent: [ '' ]) asString trimBoth.
				  clsName isEmpty ifTrue: [
					  MCPError signalInvalidParams: 'className is required.' ].
				  existingCls := self resolveClassNamed: clsName classSide: false.
				  hasSuper := args includesKey: 'superclassName'.
				  hasPkg := args includesKey: 'packageName'.
				  hasTag := args includesKey: 'tag'.
				  hasSlots := args includesKey: 'slots'.
				  hasClassVars := args includesKey: 'classVariables'.
				  existingCls
					  ifNotNil: [
						  installed := Smalltalk classInstaller make: [ :builder |
							               builder fillFor: existingCls.
							               hasSuper ifTrue: [
								               superName := (args at: 'superclassName') asString trimBoth.
								               superCls := self resolveClassNamed: superName classSide: false.
								               superCls ifNil: [
									               MCPError signalInvalidParams: 'Unknown superclass: ' , superName ].
								               builder superclass: superCls ].
							               hasSlots ifTrue: [
								               | existingSlotsByName |
								               existingSlotsByName := Dictionary new.
								               existingCls localSlots do: [ :sl |
									               existingSlotsByName at: sl name asSymbol put: sl ].
								               builder slots: (((args at: 'slots') collect: [ :s |
										                 | sym |
										                 sym := s asString asSymbol.
										                 existingSlotsByName
											                 at: sym
											                 ifPresent: [ :oldSlot | oldSlot copy ]
											                 ifAbsent: [ sym ] ]) asArray) ].
							               hasClassVars ifTrue: [
								               builder sharedVariables:
									               (((args at: 'classVariables') collect: [ :s | s asString asSymbol ])
										                asArray) ].
							               hasPkg ifTrue: [
								               pkgName := (args at: 'packageName') asString trimBoth.
								               pkgName isEmpty ifFalse: [
									               pkgName ~= ([ existingCls package name asString ]
										                on: Error
										                do: [ '' ]) ifTrue: [ builder tag: nil ].
									               builder package: pkgName ] ].
							               hasTag ifTrue: [
								               tagName := (args at: 'tag') ifNotNil: [ :t | t asString trimBoth ].
								               builder tag: ((tagName isNil or: [ tagName isEmpty ])
										                ifTrue: [ nil ]
										                ifFalse: [ tagName ]) ] ] ]
					  ifNil: [
						  superName := (args at: 'superclassName' ifAbsent: [ 'Object' ]) asString trimBoth.
						  superName isEmpty ifTrue: [ superName := 'Object' ].
						  pkgName := (args at: 'packageName' ifAbsent: [ '' ]) asString trimBoth.
						  pkgName isEmpty ifTrue: [
							  MCPError signalInvalidParams:
								  'packageName is required when defining a new class.' ].
						  superCls := self resolveClassNamed: superName classSide: false.
						  superCls ifNil: [
							  MCPError signalInvalidParams: 'Unknown superclass: ' , superName ].
						  installed := Smalltalk classInstaller make: [ :builder |
							               builder
								               superclass: superCls;
								               name: clsName asSymbol;
								               slots: (((args at: 'slots' ifAbsent: [ #(  ) ]) collect: [ :s |
										                 s asString asSymbol ]) asArray);
								               sharedVariables:
									               (((args at: 'classVariables' ifAbsent: [ #(  ) ]) collect: [ :s |
											                 s asString asSymbol ]) asArray);
								               package: pkgName.
							               hasTag ifTrue: [
								               tagName := (args at: 'tag') ifNotNil: [ :t | t asString trimBoth ].
								               (tagName notNil and: [ tagName notEmpty ]) ifTrue: [
									               builder tag: tagName ] ] ] ].
				  server jsonCodec encode: (OrderedDictionary new
						   at: 'status' put: 'installed';
						   at: 'className' put: installed name asString;
						   at: 'superclassName'
						   put: (installed superclass ifNotNil: [ :s | s name asString ]);
						   at: 'layoutClass' put: installed classLayout class name asString;
						   at: 'slots' put: (installed instVarNames collect: #asString) asArray;
						   at: 'classVariables' put: (installed classVarNames collect: #asString) asArray;
						   at: 'packageName' put: ([ installed package name asString ] on: Error do: [ '' ]);
						   yourself) ])
			 requiredProfile: #development;
			 annotations: self mutatingToolAnnotations;
			 inputSchema: (OrderedDictionary new
					  at: 'type' put: 'object';
					  at: 'properties'
					  put: (OrderedDictionary new
							   at: 'className'
							   put: (OrderedDictionary new
									    at: 'type' put: 'string';
									    at: 'description' put: 'New or existing class name';
									    yourself);
							   at: 'superclassName'
							   put: (OrderedDictionary new
									    at: 'type' put: 'string';
									    at: 'description' put: 'Superclass name (defaults to existing superclass or Object)';
									    yourself);
							   at: 'packageName'
							   put: (OrderedDictionary new
									    at: 'type' put: 'string';
									    at: 'description' put: 'Package name (defaults to existing class package)';
									    yourself);
							   at: 'tag'
							   put: (OrderedDictionary new
									    at: 'type' put: 'string';
									    at: 'description' put: 'Optional package tag (preserves existing tag if omitted)';
									    yourself);
							   at: 'slots'
							   put: (OrderedDictionary new
									    at: 'type' put: 'array';
									    at: 'items' put: (OrderedDictionary new at: 'type' put: 'string'; yourself);
									    at: 'description' put: 'Instance variable slot names (preserves existing slots if omitted)';
									    yourself);
							   at: 'classVariables'
							   put: (OrderedDictionary new
									    at: 'type' put: 'array';
									    at: 'items' put: (OrderedDictionary new at: 'type' put: 'string'; yourself);
									    at: 'description' put: 'Class variable names (preserves existing classVariables if omitted)';
									    yourself);
							   yourself);
					  at: 'required' put: #( 'className' );
					  at: 'additionalProperties' put: false;
					  yourself);
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_screenshot'
			  description: 'Capture the live Pharo Morphic World or active window as a PNG image content block.'
			  handler: [ :args |
				  | form pngStream |
				  form := self captureScreenshotFormForTarget:
						          (args at: 'target' ifAbsent: [ 'world' ]).
				  pngStream := WriteStream on: ByteArray new.
				  PNGReadWriter putForm: form onStream: pngStream.
				  MCPContent pngBytes: pngStream contents ])
			 requiredProfile: #development;
			 requiresUIThread: true;
			 annotations: self screenshotToolAnnotations;
			 inputSchema: (OrderedDictionary new
					  at: 'type' put: 'object';
					  at: 'properties'
					  put: (OrderedDictionary new
							   at: 'target'
							   put: (OrderedDictionary new
									    at: 'type' put: 'string';
									    at: 'enum' put: #( 'world' 'activeWindow' );
									    at: 'default' put: 'world';
									    at: 'description'
									    put: 'Screenshot scope: ''world'' (default full Morphic World) or ''activeWindow'' (top SystemWindow, falling back to World).';
									    yourself);
							   yourself);
					  at: 'additionalProperties' put: false;
					  yourself);
			 yourself)
]

{ #category : 'private - registration' }
MCPPharoServer class >> registerFullToolsOn: server registry: objectRegistry [

	server addTool: ((MCPTool
			  named: 'pharo_eval'
			  description: 'Evaluate a Smalltalk expression in the live image and return its printString plus an inspection handle.'
			  handler: [ :args |
				  | expr value handle |
				  expr := (args at: 'expression' ifAbsent: [ '' ]) asString.
				  expr trimBoth isEmpty ifTrue: [
					  MCPError signalInvalidParams: 'expression must not be empty.' ].
				  value := Smalltalk compiler evaluate: expr.
				  handle := objectRegistry register: value.
				  server jsonCodec encode: (OrderedDictionary new
						   at: 'handle' put: handle;
						   at: 'class' put: value class name asString;
						   at: 'printString' put: ([ value printString ] on: Error do: [ '<unprintable>' ]);
						   yourself) ])
			 requiredProfile: #full;
			 annotations: self mutatingToolAnnotations;
			 inputSchema: (self
					  schemaProperties: { ('expression' -> #( 'string' 'Smalltalk expression to evaluate' )) }
					  required: #( 'expression' ));
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_inspect'
			  description: 'Inspect slots and indexed elements of a pinned object handle from pharo_eval, or release the handle.'
			  handler: [ :args |
				  | handle release target slots indexed dict limit |
				  handle := (args at: 'handle' ifAbsent: [ '' ]) asString.
				  release := (args at: 'release' ifAbsent: [ false ]) == true.
				  release
					  ifTrue: [
						  server jsonCodec encode: (OrderedDictionary new
								   at: 'handle' put: handle;
								   at: 'released' put: (objectRegistry release: handle);
								   yourself) ]
					  ifFalse: [
						  target := objectRegistry at: handle ifAbsent: [
							            MCPError signalInvalidParams: 'Unknown or expired object handle: ' , handle ].
						  slots := OrderedDictionary new.
						  target class allInstVarNames do: [ :iv |
							  slots
								  at: iv asString
								  put: ([ (target instVarNamed: iv) printString ] on: Error do: [ '<error>' ]) ].
						  indexed := OrderedCollection new.
						  target class isVariable ifTrue: [
							  limit := target basicSize min: 50.
							  1 to: limit do: [ :i |
								  indexed add: ([ (target basicAt: i) printString ] on: Error do: [ '<error>' ]) ] ].
						  dict := OrderedDictionary new
							          at: 'handle' put: handle;
							          at: 'class' put: target class name asString;
							          at: 'printString' put: ([ target printString ] on: Error do: [ '<error>' ]);
							          at: 'slots' put: slots;
							          yourself.
						  indexed notEmpty ifTrue: [ dict at: 'indexedElements' put: indexed asArray ].
						  server jsonCodec encode: dict ] ])
			 requiredProfile: #full;
			 annotations: self mutatingToolAnnotations;
			 inputSchema: (self
					  schemaProperties: {
							  ('handle' -> #( 'string' 'Object handle returned by pharo_eval (e.g. obj_1)' )).
							  ('release' -> #( 'boolean' 'Release handle from registry when true' )) }
					  required: #( 'handle' ));
			 yourself)
]

{ #category : 'private - registration' }
MCPPharoServer class >> registerReadOnlyToolsOn: server [

	server addTool: ((MCPTool
			  named: 'pharo_list_packages'
			  description: 'List loaded packages in the live Pharo image (optionally filtered by substring).'
			  handler: [ :args |
				  | filter names |
				  filter := (args at: 'filter' ifAbsent: [ '' ]) asString asLowercase.
				  names := self packageOrganizer packageNames collect: #asString.
				  filter notEmpty ifTrue: [
					  names := names select: [ :n | n asLowercase includesSubstring: filter ] ].
				  server jsonCodec encode: names asArray sorted ])
			 requiredProfile: #readOnly;
			 annotations: self readOnlyToolAnnotations;
			 inputSchema: (self
					  schemaProperties: { ('filter' -> #( 'string' 'Optional case-insensitive substring filter' )) }
					  required: #(  ));
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_search'
			  description: 'Fuzzy-search classes and methods in the live Pharo image (uses FzfMatcher Smith-Waterman ranking on Batteries, substring fallback on stock Pharo).'
			  handler: [ :args |
				  | query scope limit |
				  query := (args at: 'query' ifAbsent: [ '' ]) asString.
				  scope := (args at: 'scope' ifAbsent: [ 'classes' ]) asString asLowercase.
				  limit := ((args at: 'limit' ifAbsent: [ 25 ]) asInteger max: 1) min: 200.
				  query isEmpty ifTrue: [
					  MCPError signalInvalidParams: 'query must not be empty.' ].
				  server jsonCodec encode: (self searchQuery: query scope: scope limit: limit) ])
			 requiredProfile: #readOnly;
			 annotations: self readOnlyToolAnnotations;
			 inputSchema: (self
					  schemaProperties: {
							  ('query' -> #( 'string' 'Fuzzy or substring search query' )).
							  ('scope' -> #( 'string' 'classes, methods, or all (default classes)' )).
							  ('limit' -> #( 'integer' 'Maximum matches (1..200, default 25)' )) }
					  required: #( 'query' ));
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_get_class'
			  description: 'Inspect a class definition, superclass, package, slots, comment, and categorized method selectors.'
			  handler: [ :args |
				  | clsName cls |
				  clsName := (args at: 'className' ifAbsent: [ '' ]) asString.
				  cls := self resolveClassNamed: clsName classSide: false.
				  cls ifNil: [ MCPError signalInvalidParams: 'Class not found: ' , clsName ].
				  server jsonCodec encode: (self describeClass: cls) ])
			 requiredProfile: #readOnly;
			 annotations: self readOnlyToolAnnotations;
			 inputSchema: (self
					  schemaProperties: { ('className' -> #( 'string' 'Name of the class to inspect' )) }
					  required: #( 'className' ));
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_get_method'
			  description: 'Read the Smalltalk source code, protocol, and package of a method.'
			  handler: [ :args |
				  | clsName sel isMeta cls method out |
				  clsName := (args at: 'className' ifAbsent: [ '' ]) asString.
				  sel := (args at: 'selector' ifAbsent: [ '' ]) asString.
				  isMeta := (args at: 'classSide' ifAbsent: [ false ]) == true.
				  cls := self resolveClassNamed: clsName classSide: isMeta.
				  cls ifNil: [ MCPError signalInvalidParams: 'Class not found: ' , clsName ].
				  (cls includesSelector: sel asSymbol) ifFalse: [
					  MCPError signalInvalidParams:
						  'Method ' , cls name asString , '>>#' , sel , ' not found.' ].
				  method := cls >> sel asSymbol.
				  out := OrderedDictionary new
					         at: 'class' put: cls name asString;
					         at: 'selector' put: sel;
					         at: 'protocol' put: ([ method protocolName asString ]
							          on: Error
							          do: [ [ method protocol asString ] on: Error do: [ '' ] ]);
					         at: 'package' put: ([ method package name asString ] on: Error do: [ '' ]);
					         at: 'source' put: method sourceCode;
					         yourself.
				  server jsonCodec encode: out ])
			 requiredProfile: #readOnly;
			 annotations: self readOnlyToolAnnotations;
			 inputSchema: (self
					  schemaProperties: {
							  ('className' -> #( 'string' 'Class name' )).
							  ('selector' -> #( 'string' 'Method selector (without leading #)' )).
							  ('classSide' -> #( 'boolean' 'Inspect class-side method when true' )) }
					  required: #( 'className' 'selector' ));
			 yourself).

	server addTool: ((MCPTool
			  named: 'pharo_references'
			  description: 'Find implementors or senders of a selector, or references to a class.'
			  handler: [ :args |
				  | target kind limit nav refs formatted |
				  target := (args at: 'target' ifAbsent: [ '' ]) asString.
				  kind := (args at: 'kind' ifAbsent: [ 'implementors' ]) asString asLowercase.
				  limit := ((args at: 'limit' ifAbsent: [ 50 ]) asInteger max: 1) min: 500.
				  nav := SystemNavigation default.
				  refs := kind = 'senders'
					          ifTrue: [ nav allSendersOf: target asSymbol ]
					          ifFalse: [
						          kind = 'classrefs'
							          ifTrue: [
								          | cls binding |
								          cls := self resolveClassNamed: target classSide: false.
								          cls ifNil: [
									          MCPError signalInvalidParams: 'Unknown class: ' , target ].
								          binding := Smalltalk globals associationAt: cls instanceSide name.
								          nav allReferencesTo: binding ]
							          ifFalse: [ nav allImplementorsOf: target asSymbol ] ].
				  formatted := (refs first: (limit min: refs size)) collect: [ :ref |
					               ref printString ].
				  server jsonCodec encode: formatted asArray ])
			 requiredProfile: #readOnly;
			 annotations: self readOnlyToolAnnotations;
			 inputSchema: (self
					  schemaProperties: {
							  ('target' -> #( 'string' 'Selector or Class name' )).
							  ('kind' -> #( 'string' 'implementors, senders, or classRefs' )).
							  ('limit' -> #( 'integer' 'Maximum results (default 50)' )) }
					  required: #( 'target' ));
			 yourself)
]

{ #category : 'private - helpers' }
MCPPharoServer class >> resolveClassNamed: aNameString classSide: isMetaBoolean [

	| trimmed base cls |
	trimmed := (aNameString ifNil: [ '' ]) trimBoth.
	trimmed isEmpty ifTrue: [ ^ nil ].
	(trimmed endsWith: ' class') ifTrue: [
		base := (trimmed allButLast: ' class' size) trimBoth.
		cls := Smalltalk globals at: base asSymbol ifAbsent: [ nil ].
		^ (cls notNil and: [ cls isBehavior ])
			  ifTrue: [ cls classSide ]
			  ifFalse: [ nil ] ].
	cls := Smalltalk globals at: trimmed asSymbol ifAbsent: [ nil ].
	(cls notNil and: [ cls isBehavior ]) ifFalse: [ ^ nil ].
	^ isMetaBoolean
		  ifTrue: [ cls classSide ]
		  ifFalse: [ cls instanceSide ]
]

{ #category : 'private - helpers' }
MCPPharoServer class >> runTestsWithArguments: args codec: jsonCodec [

	| pkgName clsName sel suite testClasses result failures errors |
	pkgName := (args at: 'packageName' ifAbsent: [ '' ]) asString trimBoth.
	clsName := (args at: 'className' ifAbsent: [ '' ]) asString trimBoth.
	sel := (args at: 'selector' ifAbsent: [ '' ]) asString trimBoth.
	(pkgName isEmpty and: [ clsName isEmpty ]) ifTrue: [
		MCPError signalInvalidParams: 'Specify packageName or className for pharo_run_tests.' ].
	suite := TestSuite named: (clsName ifEmpty: [ pkgName ]).
	clsName notEmpty
		ifTrue: [
			| cls |
			cls := self resolveClassNamed: clsName classSide: false.
			(cls notNil and: [ cls isTestCase ]) ifFalse: [
				MCPError signalInvalidParams: 'Unknown TestCase class: ' , clsName ].
			sel notEmpty
				ifTrue: [ suite addTest: (cls selector: sel asSymbol) ]
				ifFalse: [ cls addToSuiteFromSelectors: suite ] ]
		ifFalse: [
			| pkg |
			pkg := self packageOrganizer
				       packageNamed: pkgName
				       ifAbsent: [ MCPError signalInvalidParams: 'Unknown package: ' , pkgName ].
			testClasses := pkg definedClasses select: [ :c |
				               c isTestCase and: [ c isAbstract not ] ].
			testClasses do: [ :c | c addToSuiteFromSelectors: suite ] ].
	result := suite run.
	failures := result failures asArray collect: [ :tc | tc printString ].
	errors := result errors asArray collect: [ :tc | tc printString ].
	^ jsonCodec encode: (OrderedDictionary new
			   at: 'runCount' put: result runCount;
			   at: 'passedCount' put: result passed size;
			   at: 'skippedCount' put: result skipped size;
			   at: 'failureCount' put: failures size;
			   at: 'errorCount' put: errors size;
			   at: 'failures' put: failures;
			   at: 'errors' put: errors;
			   yourself)
]

{ #category : 'private - helpers' }
MCPPharoServer class >> schemaProperties: associationsArray required: requiredArray [

	| props schema |
	props := OrderedDictionary new.
	associationsArray do: [ :assoc |
		props
			at: assoc key
			put: (OrderedDictionary new
					 at: 'type' put: assoc value first;
					 at: 'description' put: assoc value second;
					 yourself) ].
	schema := OrderedDictionary new
		          at: 'type' put: 'object';
		          at: 'properties' put: props;
		          at: 'additionalProperties' put: false;
		          yourself.
	requiredArray notEmpty ifTrue: [ schema at: 'required' put: requiredArray ].
	^ schema
]

{ #category : 'private - helpers' }
MCPPharoServer class >> searchQuery: queryString scope: scopeString limit: limitInteger [

	| candidates fzfClass lc matches |
	candidates := OrderedCollection new.
	(scopeString = 'classes' or: [ scopeString = 'all' ]) ifTrue: [
		Smalltalk globals allClasses do: [ :cls | candidates add: cls name asString ] ].
	(scopeString = 'methods' or: [ scopeString = 'all' ]) ifTrue: [
		Smalltalk globals allClasses do: [ :cls |
			cls selectorsDo: [ :sel |
				candidates add: cls name asString , '>>#' , sel asString ] ] ].
	fzfClass := Smalltalk globals at: #FzfMatcher ifAbsent: [ nil ].
	fzfClass ifNotNil: [
		matches := (fzfClass new
			            topK: limitInteger;
			            yourself) filter: candidates asArray query: queryString.
		^ (matches collect: [ :m | m item ]) asArray ].
	lc := queryString asLowercase.
	matches := candidates select: [ :item | item asLowercase includesSubstring: lc ].
	^ (matches first: (limitInteger min: matches size)) asArray
]

{ #category : 'instance creation' }
MCPPharoServer class >> server [

	^ self serverWithProfile: #readOnly
]

{ #category : 'instance creation' }
MCPPharoServer class >> serverWithProfile: aProfileSymbol [

	| server registry |
	server := MCPServer new
		          serverName: 'pharo-live-mcp';
		          serverVersion: '1.0.0';
		          instructions: 'Live Pharo Smalltalk image introspection, fuzzy search, SUnit runner, and object inspector.';
		          yourself.
	registry := MCPObjectRegistry new.
	self registerReadOnlyToolsOn: server.
	self registerDevelopmentToolsOn: server.
	self registerFullToolsOn: server registry: registry.
	self registerBuiltInResourcesOn: server.
	self registerBuiltInPromptsOn: server.
	server capabilityProfile: aProfileSymbol.
	^ server
]

{ #category : 'starting' }
MCPPharoServer class >> startDevelopmentOnPort: portInteger [

	^ self startOnPort: portInteger profile: #development
]

{ #category : 'starting' }
MCPPharoServer class >> startFullOnPort: portInteger [

	^ self startOnPort: portInteger profile: #full
]

{ #category : 'starting' }
MCPPharoServer class >> startOnPort: portInteger [

	^ self startOnPort: portInteger profile: #readOnly
]

{ #category : 'starting' }
MCPPharoServer class >> startOnPort: portInteger profile: aProfileSymbol [

	| srv http |
	self stopCurrent.
	srv := self serverWithProfile: aProfileSymbol.
	http := MCPZnHttpServer on: srv port: portInteger.
	http start.
	currentHttpServer := http.
	^ http
]

{ #category : 'starting' }
MCPPharoServer class >> startReadOnlyOnPort: portInteger [

	^ self startOnPort: portInteger profile: #readOnly
]

{ #category : 'starting' }
MCPPharoServer class >> startStdio [

	^ self startStdioWithProfile: #readOnly
]

{ #category : 'starting' }
MCPPharoServer class >> startStdioWithProfile: aProfileSymbol [

	| srv |
	srv := self serverWithProfile: aProfileSymbol.
	^ MCPStdioServerTransport startOnStandardIOForServer: srv quitOnEof: true
]

{ #category : 'starting' }
MCPPharoServer class >> stopCurrent [

	currentHttpServer ifNotNil: [
		[ currentHttpServer stop ] on: Error do: [ ].
		currentHttpServer := nil ]
]
