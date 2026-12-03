<?php
require_once __DIR__.'/../lib/ios_geo.php';
$checks = 0;
function check($condition, string $label): void {
    global $checks; ++$checks;
    if (!$condition) throw new RuntimeException($label);
}
$now = strtotime('2026-11-12 10:00:00 UTC'); // Thursday, 13:00 Moscow / 15:00 Ekaterinburg
$nanny = ['city'=>'msk','working_schedule'=>'{"4":[{"from":"12:00","to":"14:00"}]}'];
check(ios_geo_schedule_open($nanny,$now),'ISO Thursday');
foreach (['','null','[]','{"4":"broken"}','{"4":[{"from":"25:00","to":"26:00"}]}',
          '{"4":[{"from":"14:00","to":"12:00"}]}','{"0":[{"from":"00:00","to":"23:59"}]}'] as $schedule) {
    check(!ios_geo_schedule_open(array_replace($nanny,['working_schedule'=>$schedule]),$now),'invalid/empty schedule denies');
}
check(!ios_geo_schedule_open(array_replace($nanny,['city'=>'ekb']),$now),'city timezone');
check(!ios_geo_schedule_open(array_replace($nanny,['city'=>'unknown']),$now),'unknown timezone denies');
check(!ios_geo_schedule_open($nanny,$now+3600),'end exclusive');
$point = ['action'=>'point','lat'=>55.75,'lng'=>37.61,'accuracy'=>12.0,'speed'=>5.0,'timestamp'=>$now*1000,'trip_id'=>10,'session_user_id'=>1];
check(ios_geo_point_valid($point,$now),'valid point');
foreach (['lat'=>INF,'lng'=>181,'accuracy'=>201,'timestamp'=>($now-31)*1000,'speed'=>-1] as $key=>$value)
    check(!ios_geo_point_valid(array_replace($point,[$key=>$value]),$now),'invalid '.$key);
check(!ios_geo_point_valid(array_replace($point,['timestamp'=>($now+6)*1000]),$now),'future fix');
check(!ios_geo_point_valid(array_replace($point,['lat'=>'55.75']),$now),'strict JSON number');

if (!in_array('sqlite',PDO::getAvailableDrivers(),true)) {
    echo "$checks pure checks passed; SQL tests SKIPPED (pdo_sqlite missing)\n"; exit;
}
$db = new PDO('sqlite::memory:',null,null,[PDO::ATTR_ERRMODE=>PDO::ERRMODE_EXCEPTION]);
$db->exec('CREATE TABLE user (id INTEGER PRIMARY KEY,login TEXT,pass TEXT,level TEXT,role_chosen TEXT);
 CREATE TABLE nanny_application (id INTEGER PRIMARY KEY,user_id INTEGER,city TEXT,moderation_status TEXT,geo_tracking TEXT,working_schedule TEXT,last_geo_at TEXT,last_lat REAL,last_lng REAL);
 CREATE TABLE "order" (id INTEGER PRIMARY KEY,status TEXT);
 CREATE TABLE order_trip (id INTEGER PRIMARY KEY,order_id INTEGER,nanny_id INTEGER,status TEXT);
 CREATE TABLE trip_geo_log (id INTEGER PRIMARY KEY,trip_id INTEGER,user_id INTEGER,source TEXT,lat REAL,lng REAL,accuracy REAL,speed REAL,created_at TEXT);
 INSERT INTO user VALUES (1,"fixture","hash","normal","nanny");
 INSERT INTO nanny_application VALUES (2,1,"msk","active","during_trip",NULL,NULL,NULL,NULL);
 INSERT INTO "order" VALUES (3,"active");
 INSERT INTO order_trip VALUES (10,3,2,"scheduled");');
$cookies = ['sfuser'=>'1','sfpass'=>'hash','sfsalt'=>hash('sha256','test-secretfixture')];
$call = function($input=['action'=>'status'], $override=[], $session=[]) use ($db,$cookies,$now) {
    return ios_geo_request($db,array_replace($cookies,$override),'test-secret',$input,$now,$session);
};
$db->exec('UPDATE user SET level="admin",role_chosen="parent";UPDATE order_trip SET status="nanny_on_way"');
check($call(['action'=>'status'],[],['admin_view_as'=>'nanny'])[1]['allowed']===true,'phone nanny session independent of desktop parent');
check($call(['action'=>'status'],[],['admin_view_as'=>'parent'])[1]['allowed']===false,'desktop parent session stays untracked');
$db->exec('UPDATE user SET role_chosen="admin"');
check($call(['action'=>'status'],[],['admin_view_as'=>'nanny'])[1]['allowed']===true,'other device default change cannot stop phone');
check($call(['action'=>'status','role'=>'nanny'])[1]['allowed']===false,'posted role is not authority');
check($call(['action'=>'status'],[],['admin_view_as'=>'nanny','impersonate_real_uid'=>9])[0]===401,'session mask denied');
$db->exec('UPDATE user SET level="normal",role_chosen="parent"');
check($call(['action'=>'status'],[],['admin_view_as'=>'nanny'])[1]['allowed']===false,'normal user cannot borrow administrative view');
$db->exec('UPDATE user SET role_chosen="nanny";UPDATE order_trip SET status="scheduled"');
$count = function() use ($db) {return (int)$db->query('SELECT COUNT(*) FROM trip_geo_log')->fetchColumn();};
check($call()[1]['allowed']===false,'scheduled not tracking');
check($call($point)[0]===403 && $count()===0,'scheduled fix not stored');
check($call(['action'=>'status','user_id'=>999])[1]['user_id']===1,'posted uid ignored');
foreach ([['sfpass'=>'wrong'],['sfsalt'=>'wrong'],['sfuser_direct'=>'5'],['sfuser'=>'999'],['ttimp'=>'9.fixture']] as $override)
    check($call(['action'=>'status'],$override)[0]===401,'bad cookie / impersonation');
check(ios_geo_request($db,[],'test-secret',['action'=>'status','user_id'=>1,'fcm_token'=>'x'],$now)[0]===401,'no cookie fallback');
$db->exec('UPDATE order_trip SET status="nanny_on_way"');
check($call()[1]['allowed']===true && $call()[1]['trip_id']===10,'own active trip');
$db->exec('UPDATE nanny_application SET moderation_status="docs_submitted"');
check($call()[1]['allowed']===true,'same documents-submitted work eligibility as web');
$db->exec('UPDATE nanny_application SET moderation_status="rejected"');
check($call()[0]===403,'rejected nanny denied');
$db->exec('UPDATE nanny_application SET moderation_status="active"');
check($call(array_replace($point,['session_user_id'=>99]))[0]===403,'old account scope blocked');
check($call(array_replace($point,['trip_id'=>11]))[0]===403 && $count()===0,'foreign trip blocked');
check($call($point)[1]['stored']===true && $count()===1,'authorized fix saved');
check($db->query('SELECT source FROM trip_geo_log')->fetchColumn()==='ios','source ios');
check($db->query('SELECT last_lat FROM nanny_application')->fetchColumn()==55.75,'nanny position updated');
$db->exec('UPDATE nanny_application SET last_geo_at=NULL, geo_tracking="never"');
check($call($point)[0]===403 && $count()===1,'never revokes immediately');
$db->exec('UPDATE nanny_application SET geo_tracking="during_trip";UPDATE order_trip SET status="completed"');
check($call($point)[0]===403 && $count()===1,'completed revokes');
$db->exec('UPDATE order_trip SET status="nanny_on_way";UPDATE "order" SET status="cancelled"');
check($call($point)[0]===403 && $count()===1,'cancelled order revokes stale active trip');
$db->exec('UPDATE "order" SET status="active";UPDATE order_trip SET nanny_id=999');
check($call($point)[0]===403,'reassignment revokes');
$db->exec('UPDATE order_trip SET nanny_id=2;UPDATE user SET level="deactivated"');
check($call($point)[0]===401,'deactivation revokes');
foreach (['admin','god','editor'] as $level) {
    $db->exec('UPDATE user SET level="'.$level.'",role_chosen="nanny"');
    check($call()[0]===200,'own privileged account in nanny role allowed');
    check($call(['action'=>'status'],['sfuser_direct'=>'9'])[0]===401,'privileged mask still denied');
    $db->exec('UPDATE user SET role_chosen="parent"');
    check($call()[1]['allowed']===false,'parent role does not start background tracking');
}
$db->exec('UPDATE user SET level="normal",role_chosen="parent"');
check($call($point)[0]===403,'parent cannot track nanny');
$db->exec('UPDATE user SET role_chosen="nanny";UPDATE nanny_application SET geo_tracking="working_hours"');
check(!$call()[1]['allowed'],'empty schedule no all-day tracking');
$s=$db->prepare('UPDATE nanny_application SET working_schedule=?');$s->execute([$nanny['working_schedule']]);
check($call()[1]['allowed'],'explicit working hours');
$db->exec('INSERT INTO order_trip VALUES (11,3,2,"kid_in_car")');
check(!$call()[1]['allowed'] && $call($point)[0]===403,'ambiguous trips fail closed');
$db->exec('DELETE FROM order_trip WHERE id=11;UPDATE order_trip SET status="completed"');
check($call()[1]['allowed'] && $call()[1]['trip_id']===0,'working hours without active trip');
$outside = array_replace($point,['trip_id'=>0]);
check($call($point)[0]===403,'delayed active-trip scope cannot become outside-trip fix');
check($call($outside)[1]['stored'] && $count()===1,'working hours updates nanny only');
$s=$db->prepare('UPDATE nanny_application SET last_geo_at=?');$s->execute([date('Y-m-d H:i:s',$now-1)]);
check($call($outside)[1]['stored']===false && $count()===1,'rapid duplicate not written');
$db->exec('UPDATE order_trip SET status="nanny_on_way";UPDATE nanny_application SET last_geo_at=NULL,last_lat=1,last_lng=2;
 CREATE TRIGGER fail_geo BEFORE INSERT ON trip_geo_log BEGIN SELECT RAISE(ABORT,"isolated database error"); END;');
try { $call($point); check(false,'database failure expected'); }
catch (PDOException $e) { check(!$db->inTransaction(),'database error rolls back'); }
check($db->query('SELECT last_lat FROM nanny_application')->fetchColumn()==1 && $count()===1,'failed write leaves no partial position');
check(!$db->inTransaction(),'all requests release transaction');
echo "$checks checks passed; isolated SQLite, no network or production rows\n";
