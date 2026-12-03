<?php
require_once __DIR__.'/../lib/trip_geo_visibility.php';
$checks=0;
function check($yes,$name){global $checks;++$checks;if(!$yes)throw new RuntimeException($name);}
$route=['points'=>[['lat'=>55.75,'lng'=>37.61]]];
$near=['lat'=>55.751,'lng'=>37.61,'live'=>true];$far=['lat'=>55.78,'lng'=>37.61,'live'=>true];
foreach(['nanny_on_way','nanny_fetching','nanny_waiting'] as $status){
 check(trip_geo_visible_point($near,$route,$status,true)['point']===$near,'near visible');
 $hidden=trip_geo_visible_point($far,$route,$status,true);
 check($hidden['point']===null&&$hidden['hidden_before_pickup'],'far hidden');
 check(trip_geo_visible_point($near,[],$status,true)['point']===null,'missing pickup fails closed');
}
foreach(['scheduled','cancelled','completed','delivered','finished_problem'] as $status)
 check(trip_geo_visible_point($far,$route,$status,true)['point']===null,'terminal/prestart no coordinates');
check(trip_geo_visible_point($far,$route,'kid_in_car',true)['point']===$far,'child in car visible');
check(trip_geo_visible_point(array_replace($near,['live'=>false]),$route,'kid_in_car',true)['point']===null,'stale not exposed as current');
check(trip_geo_visible_point(array_replace($near,['lat'=>INF]),$route,'kid_in_car',true)['point']===null,'invalid fix');
check(trip_geo_visible_point($far,$route,'nanny_on_way',false)['point']===$far,'authorized nanny/admin unchanged');
echo "$checks visibility checks passed; no DB/network\n";
