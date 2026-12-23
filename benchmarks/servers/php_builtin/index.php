<?php
declare(strict_types=1);

const MAX_BODY_BYTES = 1024 * 1024;
const DEFAULT_ITERATIONS = 20000;
const MAX_ITERATIONS = 200000;

function writeJson(int $status, array $payload): void
{
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
    header('X-Content-Type-Options: nosniff');
    header('X-Frame-Options: DENY');
    header('Referrer-Policy: no-referrer');
    echo json_encode($payload, JSON_UNESCAPED_SLASHES);
}

function writeError(int $status, string $detail): void
{
    writeJson($status, ['status' => $status, 'detail' => $detail]);
}

function readBoundedJson(): ?array
{
    if (isset($_SERVER['CONTENT_LENGTH']) && is_numeric($_SERVER['CONTENT_LENGTH'])) {
        if ((int)$_SERVER['CONTENT_LENGTH'] > MAX_BODY_BYTES) {
            writeError(413, 'Request body exceeds limit.');
            return null;
        }
    }

    $stream = fopen('php://input', 'rb');
    if ($stream === false) {
        writeError(400, 'Failed to read request body.');
        return null;
    }

    $raw = stream_get_contents($stream, MAX_BODY_BYTES + 1);
    fclose($stream);

    if ($raw === false) {
        writeError(400, 'Failed to read request body.');
        return null;
    }
    if (strlen($raw) > MAX_BODY_BYTES) {
        writeError(413, 'Request body exceeds limit.');
        return null;
    }

    try {
        $decoded = json_decode($raw, true, 16, JSON_THROW_ON_ERROR);
    } catch (JsonException) {
        writeError(400, 'Invalid JSON body.');
        return null;
    }

    if (!is_array($decoded) || array_is_list($decoded)) {
        writeError(400, 'Expected JSON object.');
        return null;
    }

    return $decoded;
}

try {
    $method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
    $uri = $_SERVER['REQUEST_URI'] ?? '/';
    $path = parse_url($uri, PHP_URL_PATH) ?: '/';

    if ($method === 'GET' && $path === '/healthz') {
        writeJson(200, ['ok' => true]);
        return;
    }

    if ($method === 'GET' && str_starts_with($path, '/v1/items/')) {
        $id = trim(rawurldecode(substr($path, strlen('/v1/items/'))));
        if ($id === '' || str_contains($id, '/')) {
            writeError(400, 'Invalid item id.');
            return;
        }
        $verbose = ($_GET['verbose'] ?? '') === 'true';
        if ($verbose) {
            writeJson(200, [
                'id' => $id,
                'name' => 'item-' . $id,
                'priceCents' => 1999,
                'inStock' => true,
                'tags' => ['backend', 'benchmark', 'php'],
            ]);
            return;
        }
        writeJson(200, [
            'id' => $id,
            'name' => 'item-' . $id,
        ]);
        return;
    }

    if ($method === 'POST' && $path === '/v1/orders') {
        $body = readBoundedJson();
        if ($body === null) {
            return;
        }

        $cid = is_string($body['customerId'] ?? null) ? trim($body['customerId']) : '';
        $sku = is_string($body['sku'] ?? null) ? trim($body['sku']) : '';
        $qty = $body['quantity'] ?? null;

        $errors = [];
        if ($cid === '' || strlen($cid) > 64) {
            $errors['customerId'] = ['must be 1..64 characters'];
        }
        if ($sku === '' || strlen($sku) > 64) {
            $errors['sku'] = ['must be 1..64 characters'];
        }
        if (!is_int($qty) || $qty < 1 || $qty > 1000) {
            $errors['quantity'] = ['must be an integer in [1, 1000]'];
        }

        if ($errors !== []) {
            writeJson(400, ['status' => 400, 'errors' => $errors]);
            return;
        }

        writeJson(201, [
            'orderId' => 'ord-' . $cid . '-' . $sku,
            'customerId' => $cid,
            'sku' => $sku,
            'quantity' => $qty,
            'totalCents' => $qty * 1999,
            'status' => 'created',
        ]);
        return;
    }

    if ($method === 'POST' && $path === '/v1/hash') {
        $body = readBoundedJson();
        if ($body === null) {
            return;
        }

        $password = is_string($body['password'] ?? null) ? $body['password'] : '';
        $salt = is_string($body['salt'] ?? null) ? $body['salt'] : '';
        $iters = array_key_exists('iterations', $body) ? $body['iterations'] : DEFAULT_ITERATIONS;

        if ($password === '' || $salt === '') {
            writeError(400, 'password and salt are required.');
            return;
        }
        if (!is_int($iters) || $iters < 1 || $iters > MAX_ITERATIONS) {
            writeError(400, 'iterations out of range.');
            return;
        }

        $rawKey = hash_pbkdf2('sha256', $password, $salt, $iters, 32, true);
        writeJson(200, [
            'algorithm' => 'pbkdf2-sha256',
            'hex' => bin2hex($rawKey),
            'iterations' => $iters,
        ]);
        return;
    }

    writeError(404, 'Not found.');
} catch (Throwable) {
    writeError(500, 'Internal server error.');
}
