<?php
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
function ios_geo_reply(int $status, array $body): void {
    http_response_code($status); echo json_encode($body, JSON_UNESCAPED_UNICODE); exit;
}
if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') ios_geo_reply(405, ['ok'=>false,'error'=>'method']);
// Custom header + JSON prevent browser cross-site form writes. No CORS granted.
if (($_SERVER['HTTP_X_DOBRA_IOS'] ?? '') !== '1'
    || strtolower(trim(explode(';', $_SERVER['CONTENT_TYPE'] ?? '')[0])) !== 'application/json')
    ios_geo_reply(403, ['ok'=>false,'error'=>'client']);
if (isset($_SERVER['HTTP_ORIGIN']) && !in_array($_SERVER['HTTP_ORIGIN'],
    ['https://app.xn--80abi4blna6hcs.xn--p1ai','https://xn--80abi4blna6hcs.xn--p1ai'], true))
    ios_geo_reply(403, ['ok'=>false,'error'=>'origin']);
$raw = file_get_contents('php://input', false, null, 0, 4097);
if (strlen($raw) > 4096 || !is_array($input = json_decode($raw, true)))
    ios_geo_reply(400, ['ok'=>false,'error'=>'json']);
try {
    // Deliberately avoid legacy auth bootstrap: no dev_auth, posted uid or FCM fallback.
    require_once dirname(__DIR__).'/_config.php';
    require_once dirname(__DIR__).'/lib/db.php';
    require_once dirname(__DIR__).'/lib/ios_geo.php';
    [$status, $body] = ios_geo_request(db(), $_COOKIE, (string)($GLOBALS['simsor'] ?? ''), $input, time(), ios_geo_session_snapshot($_COOKIE));
    // Metadata only: distinguish accepted native iOS fixes from Android updates
    // to the shared last_geo_at. Never log coordinates, cookies or request bodies.
    if (($input['action'] ?? '') === 'point' && $status === 200 && !empty($body['ok'])) {
        error_log('ios_geo point uid='.(int)($body['user_id'] ?? 0)
            .' trip='.(int)($body['trip_id'] ?? 0).' stored='.(!empty($body['stored']) ? '1' : '0'));
    }
    if ($status === 200 && ($diagnostic = ios_geo_diagnostic_line($input, $body)) !== null) error_log($diagnostic);
    ios_geo_reply($status, $body);
} catch (Throwable $e) {
    error_log('ios_geo: request failed ('.get_class($e).')');
    ios_geo_reply(503, ['ok'=>false,'error'=>'unavailable']);
}
