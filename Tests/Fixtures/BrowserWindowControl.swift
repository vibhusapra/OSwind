// Explicit owned-browser integration fixture, never used by unattended capture.
import Foundation
import AppKit
import Carbon
func four(_ s:String)->FourCharCode{s.utf8.reduce(0){($0<<8)|UInt32($1)}}
struct Failure:Error{let stage:String,status:OSStatus;init<T:BinaryInteger>(_ stage:String,_ status:T){self.stage=stage;self.status=OSStatus(status)}}
func checked<T:BinaryInteger>(_ status:T,_ stage:String)throws{if status != 0 {throw Failure(stage,status)}}
var record:[String:Any]=["promptRequested":false,"scope":"Owned synthetic-profile first-window minimization only. No page title/URL or existing user profile access."]
do {
 guard CommandLine.arguments.count==3,let pid=Int32(CommandLine.arguments[1]),pid>0,let app=NSRunningApplication(processIdentifier:pid),!app.isTerminated,app.bundleIdentifier=="com.google.Chrome",let started=app.launchDate else {throw Failure("explicit owned target",paramErr)}
 let profile=CommandLine.arguments[2],profileURL=URL(fileURLWithPath:CommandLine.arguments[2]),caseRoot=URL(fileURLWithPath:CommandLine.arguments[2]).deletingLastPathComponent()
 guard profileURL.lastPathComponent=="profile",profileURL.standardizedFileURL.path==profile,caseRoot.resolvingSymlinksInPath().path==caseRoot.path,
       (try? Data(contentsOf:caseRoot.appendingPathComponent("owned-browser-fixture")))==Data("OSwind owned browser privacy fixture v1".utf8) else {throw Failure("owned fixture marker",paramErr)}
 let inspect=Process();inspect.executableURL=URL(fileURLWithPath:"/bin/ps");inspect.arguments=["-p",String(pid),"-o","command="];let pipe=Pipe();inspect.standardOutput=pipe;try inspect.run();let command=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self);inspect.waitUntilExit();guard inspect.terminationStatus==0,command.contains(" --user-data-dir="+profile+" ") else {throw Failure("exact owned process arguments",paramErr)}
 var selected=pid,target=AEDesc(),container=AEDesc(),window=AEDesc(),property=AEDesc(),key=AEDesc(),indexKey=AEDesc();defer{AEDisposeDesc(&target);AEDisposeDesc(&container);AEDisposeDesc(&window);AEDisposeDesc(&property);AEDisposeDesc(&key);AEDisposeDesc(&indexKey)}
 try checked(AECreateDesc(DescType(typeKernelProcessID),&selected,MemoryLayout<pid_t>.size,&target),"target")
 for event in [kAEGetData,kAESetData] {try checked(AEDeterminePermissionToAutomateTarget(&target,AEEventClass(kAECoreSuite),AEEventID(event),false),"no-prompt permission")}
 try checked(AECreateDesc(DescType(typeNull),nil,0,&container),"container");let index=NSAppleEventDescriptor(int32:1);try checked(AEDuplicateDesc(index.aeDesc,&indexKey),"index key");try checked(CreateObjSpecifier(DescType(four("cwin")),&container,DescType(formAbsolutePosition),&indexKey,false,&window),"owned first window");let code=NSAppleEventDescriptor(typeCode:four("pmnd"));try checked(AEDuplicateDesc(code.aeDesc,&key),"property key");try checked(CreateObjSpecifier(DescType(typeProperty),&window,DescType(formPropertyID),&key,false,&property),"minimized property")
 func send(_ eventID:AEEventID,_ data:NSAppleEventDescriptor?=nil)throws->NSAppleEventDescriptor {
  var event=AppleEvent(),reply=AppleEvent();defer{AEDisposeDesc(&event);AEDisposeDesc(&reply)};try checked(AECreateAppleEvent(AEEventClass(kAECoreSuite),eventID,&target,AEReturnID(kAutoGenerateReturnID),AETransactionID(kAnyTransactionID),&event),"event");try checked(AEPutParamDesc(&event,AEKeyword(keyDirectObject),&property),"direct object")
  if let data {try checked(AEPutParamDesc(&event,AEKeyword(keyAEData),data.aeDesc),"set true")}
  try checked(AESendMessage(&event,&reply,AESendMode(kAEWaitReply|kAENeverInteract|kAEDoNotPromptForUserConsent|kAEDontRecord),30),"bounded send");let result=withUnsafePointer(to:&reply){NSAppleEventDescriptor(aeDescNoCopy:$0)};reply=AEDesc();if let error=result.paramDescriptor(forKeyword:AEKeyword(keyErrorNumber)),error.int32Value != 0 {throw Failure("target error",error.int32Value)};return result
 }
 func minimized()throws->Bool {let result=try send(AEEventID(kAEGetData));guard let data=result.paramDescriptor(forKeyword:AEKeyword(keyDirectObject)),data.descriptorType==DescType(typeBoolean) || data.descriptorType==DescType(typeTrue) || data.descriptorType==DescType(typeFalse) else {throw Failure("boolean response",errAEWrongDataType)};return data.booleanValue}
 record["beforeMinimized"]=try minimized();_=try send(AEEventID(kAESetData),NSAppleEventDescriptor(boolean:true));record["setAccepted"]=true;var observations=[[String:Any]](),confirmed=false
 for attempt in 0..<4 {
  do {let state=try minimized();observations.append(["attempt":attempt,"minimized":state]);if state {confirmed=true;break}}
  catch let error as Failure where error.status == -1712 {observations.append(["attempt":attempt,"status":error.status])}
  if attempt<3 {Thread.sleep(forTimeInterval:0.2)}
 }
 record["afterMinimized"]=confirmed;record["readinessObservations"]=observations;guard let current=NSRunningApplication(processIdentifier:pid),!current.isTerminated,current.launchDate==started,current.bundleIdentifier==app.bundleIdentifier else {throw Failure("target changed",procNotFound)};record["identityUnchanged"]=true
}catch let error as Failure{record["stage"]=error.stage;record["status"]=error.status}catch{record["error"]=String(describing:error)}
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys]));print("")
