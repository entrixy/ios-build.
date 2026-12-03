import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dobra_tetya/child_account.dart';
void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 const vault=MethodChannel('ru.tyotya/child-vault');
 setUp(()=>TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(vault,(call)async=>null));
 tearDown(()=>TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(vault,null));
 test('empty native vault returns no child, no parent session',()async{
  final c=ChildAccountClient();expect(await c.hasCredential(),false);
  expect(await c.request({'action':'boot'}),{'success':true,'child':null});
 });
 test('vault errors fail closed without browser credentials',()async{
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(vault,(call)async{throw PlatformException(code:'LOCKED');});
  final result=await ChildAccountClient().request({'action':'boot'});expect(result['success'],false);expect(result.containsKey('token'),false);
 });
 test('invalid code/action cannot mint or expose a credential',()async{
  final c=ChildAccountClient();expect((await c.request({'action':'connect','code':'123'}))['success'],false);expect((await c.request({'action':'parent'}))['success'],false);
  expect(ChildAccountClient.nonce(),matches(RegExp(r'^[a-f0-9]{64}$')));
 });
}
