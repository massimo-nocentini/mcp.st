"
I am an `ExecutionEnvironment` active during `MCPServer` tool, resource, and prompt handler execution.
- Any child `Process` forked inside a handler (e.g. `[ 1 / 0 ] fork` or `[ Halt now ] fork` inside `pharo_eval`) gets an `UnhandledException` handler attached via `prepareForNewProcess:`, recording the exception on the server and terminating only the runaway child process instead of crashing a headless Pharo VM.
- In-image SUnit runs (`pharo_run_tests`) delegate `runTestsBy:` cleanly to `DefaultExecutionEnvironment`.
"
Class {
	#name : 'MCPToolExecutionEnvironment',
	#superclass : 'ExecutionEnvironment',
	#instVars : [
		'server'
	],
	#category : 'MCP-Server-Core',
	#package : 'MCP-Server',
	#tag : 'Core'
}

{ #category : 'instance creation' }
MCPToolExecutionEnvironment class >> on: anMCPServer [

	^ self new
		  server: anMCPServer;
		  yourself
]

{ #category : 'controlling' }
MCPToolExecutionEnvironment >> prepareForNewProcess: aProcess [

	| ctx |
	ctx := aProcess suspendedContext.
	ctx ifNil: [ ^ self ].
	ctx sender ifNotNil: [ ^ self ].
	ctx receiver isClosure ifFalse: [ ^ self ].
	aProcess
		on: UnhandledException
		do: [ :unhandled |
			server ifNotNil: [ server recordBackgroundException: unhandled ].
			Processor activeProcess terminate ]
]

{ #category : 'testing' }
MCPToolExecutionEnvironment >> runTestsBy: aBlock [

	^ DefaultExecutionEnvironment instance runTestsBy: aBlock
]

{ #category : 'accessing' }
MCPToolExecutionEnvironment >> server [

	^ server
]

{ #category : 'accessing' }
MCPToolExecutionEnvironment >> server: anMCPServer [

	server := anMCPServer
]
