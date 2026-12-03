<?php
/** Pure parent-visibility gate; never return a pre-pickup origin on malformed routes. */
function trip_geo_visible_point(?array $point, array $route, string $status, bool $parent): array
{
    $out=['point'=>$point,'hidden_before_pickup'=>false];
    if(!$parent || !$point)return $out;
    if(!in_array($status,['nanny_on_way','nanny_fetching','nanny_waiting','kid_in_car','in_transit'],true)
        || empty($point['live'])){ $out['point']=null;return $out; }
    $valid=function($lat,$lng){return is_numeric($lat)&&is_numeric($lng)&&is_finite((float)$lat)&&is_finite((float)$lng)
        &&abs((float)$lat)<=90&&abs((float)$lng)<=180&&!((float)$lat==0.0&&(float)$lng==0.0);};
    if(!$valid($point['lat']??null,$point['lng']??null)){$out['point']=null;return $out;}
    if(in_array($status,['nanny_on_way','nanny_fetching','nanny_waiting'],true)){
        $pickup=$route['points'][0]??[];
        $lat=$pickup['lat']??$pickup['coords'][0]??null; $lng=$pickup['lng']??$pickup['coords'][1]??null;
        if(!$valid($lat,$lng)){$out['point']=null;return $out;}
        $rad=M_PI/180;
        $a=sin(((float)$lat-(float)$point['lat'])*$rad/2)**2
            +cos((float)$lat*$rad)*cos((float)$point['lat']*$rad)*sin(((float)$lng-(float)$point['lng'])*$rad/2)**2;
        $distance=6371000*2*asin(sqrt(max(0,min(1,$a))));
        if($distance>1000){$out['point']=null;$out['hidden_before_pickup']=true;}
    }
    return $out;
}
