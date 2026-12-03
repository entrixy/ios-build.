<?php
/** Cookie-authenticated iOS geo. No bootstrap, notifications or production DB in tests. */
function ios_geo_schedule_open(array $nanny, int $now): bool
{
    $zones = ['msk'=>'Europe/Moscow', 'spb'=>'Europe/Moscow', 'kzn'=>'Europe/Moscow',
              'ekb'=>'Asia/Yekaterinburg', 'vld'=>'Asia/Vladivostok'];
    $zone = $zones[$nanny['city'] ?? ''] ?? null;
    if (!$zone) return false;
    $schedule = json_decode((string)($nanny['working_schedule'] ?? ''), true);
    if (!is_array($schedule) || !$schedule) return false;
    $local = (new DateTimeImmutable('@'.$now))->setTimezone(new DateTimeZone($zone));
    $slots = $schedule[(int)$local->format('N')] ?? [];
    if (!is_array($slots)) return false;
    foreach ($slots as $slot) {
        if (!is_array($slot)) continue;
        $from = $slot['from'] ?? ''; $to = $slot['to'] ?? '';
        if (!is_string($from) || !is_string($to)
            || !preg_match('/^(?:[01]\d|2[0-3]):[0-5]\d$/D', $from)
            || !preg_match('/^(?:[01]\d|2[0-3]):[0-5]\d$/D', $to) || $from >= $to) continue;
        $time = $local->format('H:i');
        if ($time >= $from && $time < $to) return true;
    }
    return false;
}

function ios_geo_point_valid(array $point, int $now): bool
{
    foreach (['lat','lng','accuracy','timestamp'] as $key) {
        if (!isset($point[$key]) || (!is_int($point[$key]) && !is_float($point[$key]))
            || !is_finite((float)$point[$key])) return false;
    }
    $speed = $point['speed'] ?? 0;
    return (is_int($speed) || is_float($speed)) && is_finite((float)$speed) && $speed >= 0 && $speed <= 120
        && abs($point['lat']) <= 90 && abs($point['lng']) <= 180
        && !(abs($point['lat']) < 0.0001 && abs($point['lng']) < 0.0001)
        && $point['accuracy'] >= 0 && $point['accuracy'] <= 200
        && $point['timestamp'] >= ($now - 30) * 1000 && $point['timestamp'] <= ($now + 5) * 1000;
}

/** Explicit identity proof; neither JS uid nor admin impersonation is accepted. */
function ios_geo_cookie_user(?array $user, array $cookies, string $secret, bool $tracking = true): bool
{
    if (!$user || $secret === '' || (!empty($cookies['sfuser_direct']) || !empty($cookies['ttimp']))
        || (string)($cookies['sfuser'] ?? '') !== (string)$user['id']
        || !in_array(($user['level'] ?? ''), ['normal', 'admin', 'god', 'editor'], true) || ($tracking && ($user['role_chosen'] ?? '') !== 'nanny')) return false;
    return hash_equals((string)$user['pass'], (string)($cookies['sfpass'] ?? ''))
        && hash_equals(hash('sha256', $secret.$user['login']), (string)($cookies['sfsalt'] ?? ''));
}

/** Read the same short-lived PHP session as this device's WebView. Never a posted role. */
function ios_geo_session_snapshot(array $cookies): array
{
    if (session_status() === PHP_SESSION_ACTIVE) {
        $snapshot = $_SESSION; session_write_close(); return $snapshot;
    }
    $name = session_name();
    $sid = $cookies[$name] ?? '';
    if (!is_string($sid) || !preg_match('/^[a-zA-Z0-9,-]{16,128}$/D', $sid)) return [];
    if (!session_start()) return [];
    $snapshot = $_SESSION;
    session_write_close(); // Release lock immediately; also refresh the session timestamp.
    return $snapshot;
}

function ios_geo_view_user(array $user, array $session): array
{
    $role = $session['admin_view_as'] ?? null;
    if (in_array($user['level'] ?? '', ['admin','god','editor'], true)
        && is_string($role) && in_array($role, ['admin','parent','nanny','partner','accountant'], true)) {
        $user['role_chosen'] = $role;
    }
    return $user;
}

/** Entire authorization + write is one short transaction on the master. */
function ios_geo_request(PDO $db, array $cookies, string $secret, array $input, int $now, array $session = []): array
{
    if (!empty($session['impersonate_real_uid'])) return [401, ['ok'=>false,'error'=>'auth']];
    $action = $input['action'] ?? 'status';
    if (!in_array($action, ['status','point'], true)) return [400, ['ok'=>false,'error'=>'action']];
    if ($action === 'point' && !ios_geo_point_valid($input, $now)) return [400, ['ok'=>false,'error'=>'point']];
    $uid = filter_var($cookies['sfuser'] ?? null, FILTER_VALIDATE_INT);
    if (!$uid || $uid < 1) return [401, ['ok'=>false,'error'=>'auth']];
    $mysql = $db->getAttribute(PDO::ATTR_DRIVER_NAME) === 'mysql';
    $lock = $mysql ? ' FOR UPDATE' : '';
    if ($mysql) $db->exec('/* master */ START TRANSACTION'); else $db->beginTransaction();
    try {
        $query = function(string $sql, array $args) use ($db) {
            $s = $db->prepare($sql); $s->execute($args); return $s;
        };
        $user = $query('SELECT id,login,pass,level,role_chosen FROM `user` WHERE id=?'.$lock, [$uid])->fetch(PDO::FETCH_ASSOC);
        if (!ios_geo_cookie_user($user ?: null, $cookies, $secret, false)) {
            $db->rollBack(); return [401, ['ok'=>false,'error'=>'auth']];
        }
        $user = ios_geo_view_user($user, $session);
        if (($user['role_chosen'] ?? '') !== 'nanny') {
            $db->rollBack();
            return $action === 'status'
                ? [200, ['ok'=>true,'user_id'=>(int)$uid,'role'=>(string)$user['role_chosen'],
                         'allowed'=>false,'trip_id'=>0,'interval'=>300,'lease_seconds'=>30]]
                : [403, ['ok'=>false,'error'=>'tracking_stopped']];
        }
        $nanny = $query('SELECT id,city,moderation_status,geo_tracking,working_schedule,last_geo_at
                          FROM nanny_application WHERE user_id=? ORDER BY id DESC LIMIT 1'.$lock, [$uid])->fetch(PDO::FETCH_ASSOC);
        if (!$nanny || !in_array($nanny['moderation_status'], ['active','approved','docs_submitted'], true)) {
            $db->rollBack(); return [403, ['ok'=>false,'error'=>'nanny']];
        }
        $trips = $query("SELECT t.id FROM order_trip t JOIN `order` o ON o.id=t.order_id
                         WHERE t.nanny_id=? AND t.status IN ('nanny_on_way','nanny_fetching','nanny_waiting','kid_in_car')
                           AND o.status NOT IN ('cancelled','completed') ORDER BY t.id LIMIT 2".$lock, [$nanny['id']])->fetchAll(PDO::FETCH_ASSOC);
        $trip = count($trips) === 1 ? (int)$trips[0]['id'] : 0;
        $mode = $nanny['geo_tracking'];
        $allowed = count($trips) <= 1 && (($mode === 'during_trip' && $trip > 0)
            || ($mode === 'working_hours' && ios_geo_schedule_open($nanny, $now)));
        $out = ['ok'=>true, 'role'=>'nanny', 'user_id'=>(int)$uid, 'allowed'=>$allowed, 'mode'=>$mode,
                'trip_id'=>$trip, 'interval'=>$trip ? 10 : 300, 'lease_seconds'=>30];
        if ($action === 'point') {
            // Client must echo the scope it received, never redirect a delayed fix to another trip.
            if (!$allowed || ($input['session_user_id'] ?? null) !== (int)$uid
                || !isset($input['trip_id']) || !is_int($input['trip_id']) || $input['trip_id'] !== $trip) {
                $db->rollBack(); return [403, ['ok'=>false,'error'=>'tracking_stopped']];
            }
            $last = $nanny['last_geo_at'] ? strtotime($nanny['last_geo_at']) : false;
            if ($last !== false && $now - $last < 8) {
                $out['stored'] = false;
            } else {
                $lat = round($input['lat'], 7); $lng = round($input['lng'], 7);
                if ($trip) $query("INSERT INTO trip_geo_log (trip_id,user_id,source,lat,lng,accuracy,speed,created_at)
                                  VALUES (?,?,'ios',?,?,?,?,CURRENT_TIMESTAMP)",
                    [$trip,$uid,$lat,$lng,$input['accuracy'],$input['speed'] ?? 0]);
                $query('UPDATE nanny_application SET last_lat=?,last_lng=?,last_geo_at=CURRENT_TIMESTAMP WHERE id=?',
                    [$lat,$lng,$nanny['id']]);
                $out['stored'] = true;
            }
        }
        $db->commit(); return [200, $out];
    } catch (Throwable $e) {
        if ($db->inTransaction()) $db->rollBack();
        throw $e;
    }
}

/** Fixed diagnostic schema only. No raw device text, coordinates or cookies. */
function ios_geo_diagnostic_line(array $input, array $authenticated): ?string
{
    if (empty($authenticated['ok']) || (int)($authenticated['user_id'] ?? 0) <= 0 || !is_array($input['diagnostic'] ?? null)) return null;
    $d = $input['diagnostic'];
    $reasons = ['idle','poor_accuracy','stale_fix','renewing','waiting_interval','no_fix','permission_denied','acquiring','network_error','server_denied','sending','sent','retrying'];
    if (!is_string($d['reason'] ?? null) || !in_array($d['reason'], $reasons, true)) return null;
    $out = 'ios_geo diag uid='.(int)$authenticated['user_id'].' reason='.$d['reason'];
    foreach (['build','received','valid','sent','authorization','lastFixAge','lastSendAge','accuracy'] as $key) {
        if (isset($d[$key]) && is_int($d[$key]) && $d[$key] >= 0 && $d[$key] <= 1000000000) $out .= ' '.$key.'='.$d[$key];
    }
    foreach (['tracking','background','requesting','foreground','precise','backgroundEnabled'] as $key) {
        if (isset($d[$key]) && is_bool($d[$key])) $out .= ' '.$key.'='.(int)$d[$key];
    }
    return $out;
}
