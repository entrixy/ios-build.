<?php
header('Content-Type: application/json; charset=utf-8');header('Cache-Control: no-store');
function ios_push_reply(int $status,array $body):void{http_response_code($status);echo json_encode($body);exit;}
if(($_SERVER['REQUEST_METHOD']??'')!=='POST')ios_push_reply(405,['ok'=>false,'error'=>'method']);
if(($_SERVER['HTTP_X_DOBRA_IOS']??'')!=='1'||strtolower(trim(explode(';',$_SERVER['CONTENT_TYPE']??'')[0]))!=='application/json')ios_push_reply(403,['ok'=>false,'error'=>'client']);
if(isset($_SERVER['HTTP_ORIGIN'])&&!in_array($_SERVER['HTTP_ORIGIN'],['https://app.xn--80abi4blna6hcs.xn--p1ai','https://xn--80abi4blna6hcs.xn--p1ai'],true))ios_push_reply(403,['ok'=>false,'error'=>'origin']);
$raw=file_get_contents('php://input',false,null,0,4097);
if(strlen($raw)>4096||!is_array($in=json_decode($raw,true)))ios_push_reply(400,['ok'=>false,'error'=>'json']);
try{require_once dirname(__DIR__).'/_config.php';require_once dirname(__DIR__).'/lib/db.php';require_once dirname(__DIR__).'/lib/ios_push.php';
 [$status,$body]=ios_push_request(db(),$_COOKIE,(string)($GLOBALS['simsor']??''),$in,ios_geo_session_snapshot($_COOKIE));ios_push_reply($status,$body);
}catch(Throwable $e){error_log('ios_push: request failed ('.get_class($e).')');ios_push_reply(503,['ok'=>false,'error'=>'unavailable']);}
