import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dobra_tetya/child_account.dart';
void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 const vault=MethodChannel('ru.tyotya/child-vault');
 setUp((){childAccountRequested.value=false;TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(vault,(call)async=>null);});
 tearDown(()=>TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(vault,null));
 testWidgets('adult is shown without a child credential; native request opens isolated code form',(tester)async{
  await tester.pumpWidget(const MaterialApp(home:ChildAccountShell(adult:Text('Adult workspace'))));await tester.pump();
  expect(find.text('Adult workspace'),findsOneWidget);
  childAccountRequested.value=true;await tester.pump();
  expect(find.text('Adult workspace'),findsNothing);expect(find.text('Детский аккаунт'),findsOneWidget);
  expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,isNull);
  await tester.enterText(find.byType(TextField),'00001234');await tester.pump();
  expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,isNotNull);
  await tester.tap(find.text('Вернуться ко входу'));await tester.pump();
  expect(find.text('Adult workspace'),findsOneWidget);
  await tester.pumpWidget(const SizedBox());
 });
 testWidgets('vault error never falls through to adult session',(tester)async{
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(vault,(call)async{throw PlatformException(code:'LOCKED');});
  await tester.pumpWidget(const MaterialApp(home:ChildAccountShell(adult:Text('Adult workspace'))));await tester.pump();
  expect(find.text('Adult workspace'),findsNothing);expect(find.textContaining('Не удалось прочитать'),findsOneWidget);
  await tester.pumpWidget(const SizedBox());
 });
}
