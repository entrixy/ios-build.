<?php
require_once __DIR__.'/ios_geo.php';

function ios_push_request(PDO $db, array $cookies, string $secret, array $input, array $session = []): array
{
    if(!empty($session['impersonate_real_uid']))return [401,['ok'=>false,'error'=>'auth']];
    $action=$input['action']??''; $token=$input['token']??''; $receipt=$input['revocation_secret']??'';
    if (!in_array($action,['prepare','bind','revoke'],true) || !is_string($token) || strlen($token)<20 || strlen($token)>512
        || !preg_match('/^[A-Za-z0-9_:.-]+$/D',$token) || !is_string($receipt) || !preg_match('/^[a-f0-9]{64}$/D',$receipt))
        return [400,['ok'=>false,'error'=>'input']];
    $mysql=$db->getAttribute(PDO::ATTR_DRIVER_NAME)==='mysql'; $lock=$mysql?' FOR UPDATE':'';
    if($mysql)$db->exec('/* master */ START TRANSACTION');else $db->beginTransaction();
    try {
        $q=function($sql,$params=[])use($db){$s=$db->prepare($sql);$s->execute($params);return $s;};
        $hash=hash('sha256',$token);$receiptHash=hash('sha256',$receipt);
        if($action==='revoke') {
            $binding=$q('SELECT user_id,receipt_hash FROM ios_push_binding WHERE token_hash=?'.$lock,[$hash])->fetch(PDO::FETCH_ASSOC);
            if($binding && hash_equals($binding['receipt_hash'],$receiptHash)) {
                $q("UPDATE ios_push_binding SET state='revoked',revoked_at=CURRENT_TIMESTAMP WHERE token_hash=?",[$hash]);
                $q("DELETE FROM user_fcm_token WHERE fcm_token=? AND user_id=? AND platform='ios'",[$token,$binding['user_id']]);
            }
            $db->commit(); return [200,['ok'=>true]]; // No token existence/owner oracle.
        }
        $uid=filter_var($cookies['sfuser']??null,FILTER_VALIDATE_INT);
        $u=$uid?$q('SELECT id,login,pass,level,role_chosen FROM `user` WHERE id=?'.$lock,[$uid])->fetch(PDO::FETCH_ASSOC):null;
        if($u)$u=ios_geo_view_user($u,$session);
        if(!ios_geo_cookie_user($u?:null,$cookies,$secret)){$db->rollBack();return [401,['ok'=>false,'error'=>'auth']];}
        $n=$q('SELECT moderation_status FROM nanny_application WHERE user_id=? ORDER BY id DESC LIMIT 1'.$lock,[$uid])->fetch(PDO::FETCH_ASSOC);
        if(!$n || !in_array($n['moderation_status'],['active','approved','docs_submitted'],true)){$db->rollBack();return [403,['ok'=>false,'error'=>'nanny']];}
        $binding=$q('SELECT user_id,receipt_hash,state,revoked_at FROM ios_push_binding WHERE token_hash=?'.$lock,[$hash])->fetch(PDO::FETCH_ASSOC);
        if($action==='prepare') {
            if($binding && hash_equals($binding['receipt_hash'],$receiptHash) && $binding['state']==='revoked'){
                $db->rollBack();return [409,['ok'=>false,'error'=>'revoked']];
            }
            if($binding)$q("UPDATE ios_push_binding SET user_id=?,receipt_hash=?,state='prepared',revoked_at=NULL,updated_at=CURRENT_TIMESTAMP WHERE token_hash=?",[$uid,$receiptHash,$hash]);
            else $q("INSERT INTO ios_push_binding (token_hash,user_id,receipt_hash,state,updated_at) VALUES (?,?,?,'prepared',CURRENT_TIMESTAMP)",[$hash,$uid,$receiptHash]);
            $q("DELETE FROM user_fcm_token WHERE fcm_token=? AND platform='ios'",[$token]);
            $db->commit();return [200,['ok'=>true,'user_id'=>(int)$uid]];
        }
        // Activation requires an acknowledged authenticated prepare. An unknown revoke
        // never creates rows, and a cancelled/lost prepare alone cannot enable delivery.
        if(!$binding || (int)$binding['user_id']!==(int)$uid || !hash_equals($binding['receipt_hash'],$receiptHash)
            || !in_array($binding['state'],['prepared','bound'],true) || $binding['revoked_at']!==null){
            $db->rollBack();return [409,['ok'=>false,'error'=>'not_prepared']];
        }
        $q("UPDATE ios_push_binding SET state='bound',updated_at=CURRENT_TIMESTAMP WHERE token_hash=?",[$hash]);
        $existing=$q('SELECT id FROM user_fcm_token WHERE fcm_token=?'.$lock,[$token])->fetchColumn();
        if($existing)$q("UPDATE user_fcm_token SET user_id=?,platform='ios',app_version=?,updated_at=CURRENT_TIMESTAMP WHERE id=?",[$uid,substr((string)($input['app_version']??''),0,16),$existing]);
        else $q("INSERT INTO user_fcm_token (user_id,fcm_token,platform,app_version,created_at,updated_at) VALUES (?,?,'ios',?,CURRENT_TIMESTAMP,CURRENT_TIMESTAMP)",[$uid,$token,substr((string)($input['app_version']??''),0,16)]);
        $db->commit();return [200,['ok'=>true,'user_id'=>(int)$uid]];
    }catch(Throwable $e){if($db->inTransaction())$db->rollBack();throw $e;}
}

/** Pure builder: Android retains its data payload, iOS gets one visible APNs alert. */
function ios_aware_fcm_message(string $token, string $platform, array $data, int $uid): array
{
    $message=['token'=>$token,'data'=>$data];
    if($platform==='ios') {
        $message['data']['user_id']=(string)$uid;
        $message['apns']=['headers'=>['apns-push-type'=>'alert','apns-priority'=>'10'],
            'payload'=>['aps'=>['alert'=>['title'=>(string)($data['title']??''),'body'=>(string)($data['body']??'')],'sound'=>'default']]];
    }else $message['android']=['priority'=>'high'];
    return $message;
}

function ios_fcm_select_sql(bool $serviceCommand=false): string
{
    if($serviceCommand)return "SELECT fcm_token FROM user_fcm_token WHERE user_id=? AND COALESCE(platform,'android')<>'ios'";
    return "SELECT t.fcm_token,t.platform FROM user_fcm_token t WHERE t.user_id=?
        AND (COALESCE(t.platform,'android')<>'ios' OR EXISTS (
            SELECT 1 FROM ios_push_binding b JOIN `user` u ON u.id=b.user_id
            WHERE CAST(b.token_hash AS BINARY)=CAST(SHA2(t.fcm_token,256) AS BINARY) AND b.user_id=t.user_id AND b.revoked_at IS NULL AND b.state='bound'
              AND u.level='normal' AND u.role_chosen='nanny'))";
}
