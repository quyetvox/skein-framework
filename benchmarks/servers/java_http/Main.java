import com.sun.net.httpserver.Headers;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.security.NoSuchAlgorithmException;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.Executors;

public final class Main {
    private static final int MAX_BODY_BYTES = 1024 * 1024;
    private static final int DEFAULT_ITERATIONS = 20000;
    private static final int MAX_ITERATIONS = 200000;
    private static final char[] HEX = "0123456789abcdef".toCharArray();

    private static final ThreadLocal<SecretKeyFactory> PBKDF2 = ThreadLocal.withInitial(() -> {
        try {
            return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256");
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException("PBKDF2WithHmacSHA256 unavailable", e);
        }
    });

    public static void main(String[] args) throws IOException {
        int port = parseEnvInt("PORT", 8080, 1, 65535);
        int threads = parseEnvInt("JAVA_THREADS", 1, 1, 64);

        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", port), 128);
        server.setExecutor(Executors.newFixedThreadPool(threads));

        server.createContext("/healthz", ex -> handleSafely(ex, Main::handleHealthz));
        server.createContext("/v1/items/", ex -> handleSafely(ex, Main::handleItem));
        server.createContext("/v1/orders", ex -> handleSafely(ex, Main::handleOrders));
        server.createContext("/v1/hash", ex -> handleSafely(ex, Main::handleHash));
        server.createContext("/", ex -> handleSafely(ex, e -> writeError(e, 404, "Not found.")));

        server.start();
        System.out.printf("java-http listening on http://127.0.0.1:%d (threads=%d)%n", port, threads);
    }

    @FunctionalInterface
    private interface Handler {
        void handle(HttpExchange ex) throws Exception;
    }

    private static void handleSafely(HttpExchange ex, Handler handler) {
        try {
            handler.handle(ex);
        } catch (Exception e) {
            try {
                writeError(ex, 500, "Internal server error.");
            } catch (IOException ignored) {
                ex.close();
            }
        } finally {
            ex.close();
        }
    }

    private static void handleHealthz(HttpExchange ex) throws IOException {
        if (!"GET".equals(ex.getRequestMethod())) {
            writeError(ex, 405, "Method not allowed.");
            return;
        }
        writeJson(ex, 200, "{\"ok\":true}");
    }

    private static void handleItem(HttpExchange ex) throws IOException {
        if (!"GET".equals(ex.getRequestMethod())) {
            writeError(ex, 405, "Method not allowed.");
            return;
        }
        String path = ex.getRequestURI().getRawPath();
        String prefix = "/v1/items/";
        if (!path.startsWith(prefix)) {
            writeError(ex, 404, "Not found.");
            return;
        }
        String id = URLDecoder.decode(path.substring(prefix.length()), StandardCharsets.UTF_8).trim();
        if (id.isEmpty() || id.indexOf('/') >= 0) {
            writeError(ex, 400, "Invalid item id.");
            return;
        }
        String escapedId = jsonEscape(id);
        String query = ex.getRequestURI().getRawQuery();
        boolean verbose = hasQueryParam(query, "verbose", "true");
        if (verbose) {
            writeJson(ex, 200,
                    "{\"id\":\"" + escapedId + "\",\"name\":\"item-" + escapedId
                            + "\",\"priceCents\":1999,\"inStock\":true,\"tags\":[\"backend\",\"benchmark\",\"java\"]}");
        } else {
            writeJson(ex, 200,
                    "{\"id\":\"" + escapedId + "\",\"name\":\"item-" + escapedId + "\"}");
        }
    }

    private static void handleOrders(HttpExchange ex) throws IOException {
        if (!"POST".equals(ex.getRequestMethod())) {
            writeError(ex, 405, "Method not allowed.");
            return;
        }
        Map<String, Object> body = readBoundedJsonObject(ex);
        if (body == null) {
            return;
        }

        String cid = body.get("customerId") instanceof String s ? s.trim() : "";
        String sku = body.get("sku") instanceof String s ? s.trim() : "";
        Object qtyObj = body.get("quantity");
        Integer qty = qtyObj instanceof Long l && l >= Integer.MIN_VALUE && l <= Integer.MAX_VALUE
                ? l.intValue()
                : null;

        StringBuilder errs = new StringBuilder();
        if (cid.isEmpty() || cid.length() > 64) {
            appendErr(errs, "customerId", "must be 1..64 characters");
        }
        if (sku.isEmpty() || sku.length() > 64) {
            appendErr(errs, "sku", "must be 1..64 characters");
        }
        if (qty == null || qty < 1 || qty > 1000) {
            appendErr(errs, "quantity", "must be an integer in [1, 1000]");
        }

        if (!errs.isEmpty()) {
            writeJson(ex, 400, "{\"status\":400,\"errors\":{" + errs + "}}");
            return;
        }

        String ecid = jsonEscape(cid);
        String esku = jsonEscape(sku);
        int totalCents = qty * 1999;
        writeJson(ex, 201,
                "{\"orderId\":\"ord-" + ecid + "-" + esku
                        + "\",\"customerId\":\"" + ecid
                        + "\",\"sku\":\"" + esku
                        + "\",\"quantity\":" + qty
                        + ",\"totalCents\":" + totalCents
                        + ",\"status\":\"created\"}");
    }

    private static void handleHash(HttpExchange ex) throws Exception {
        if (!"POST".equals(ex.getRequestMethod())) {
            writeError(ex, 405, "Method not allowed.");
            return;
        }
        Map<String, Object> body = readBoundedJsonObject(ex);
        if (body == null) {
            return;
        }

        String password = body.get("password") instanceof String s ? s : "";
        String salt = body.get("salt") instanceof String s ? s : "";
        int iters = DEFAULT_ITERATIONS;
        if (body.containsKey("iterations")) {
            Object iterObj = body.get("iterations");
            if (!(iterObj instanceof Long l) || l < 1 || l > MAX_ITERATIONS) {
                writeError(ex, 400, "iterations out of range.");
                return;
            }
            iters = l.intValue();
        }

        if (password.isEmpty() || salt.isEmpty()) {
            writeError(ex, 400, "password and salt are required.");
            return;
        }

        PBEKeySpec spec = new PBEKeySpec(password.toCharArray(), salt.getBytes(StandardCharsets.UTF_8), iters, 256);
        byte[] derived;
        try {
            derived = PBKDF2.get().generateSecret(spec).getEncoded();
        } finally {
            spec.clearPassword();
        }

        writeJson(ex, 200,
                "{\"algorithm\":\"pbkdf2-sha256\",\"hex\":\"" + toHex(derived)
                        + "\",\"iterations\":" + iters + "}");
    }

    private static Map<String, Object> readBoundedJsonObject(HttpExchange ex) throws IOException {
        String cl = ex.getRequestHeaders().getFirst("Content-Length");
        if (cl != null) {
            try {
                if (Long.parseLong(cl.trim()) > MAX_BODY_BYTES) {
                    writeError(ex, 413, "Request body exceeds limit.");
                    return null;
                }
            } catch (NumberFormatException ignored) {
                // Fall through to streaming check.
            }
        }

        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int total = 0;
        try (InputStream in = ex.getRequestBody()) {
            int n;
            while ((n = in.read(buf)) != -1) {
                total += n;
                if (total > MAX_BODY_BYTES) {
                    writeError(ex, 413, "Request body exceeds limit.");
                    return null;
                }
                out.write(buf, 0, n);
            }
        }

        String raw = out.toString(StandardCharsets.UTF_8);
        try {
            return parseFlatJsonObject(raw);
        } catch (IllegalArgumentException e) {
            writeError(ex, 400, "Invalid JSON body.");
            return null;
        }
    }

    private static void writeJson(HttpExchange ex, int status, String json) throws IOException {
        byte[] bytes = json.getBytes(StandardCharsets.UTF_8);
        Headers h = ex.getResponseHeaders();
        h.set("Content-Type", "application/json; charset=utf-8");
        h.set("X-Content-Type-Options", "nosniff");
        h.set("X-Frame-Options", "DENY");
        h.set("Referrer-Policy", "no-referrer");
        ex.sendResponseHeaders(status, bytes.length);
        try (OutputStream os = ex.getResponseBody()) {
            os.write(bytes);
        }
    }

    private static void writeError(HttpExchange ex, int status, String detail) throws IOException {
        writeJson(ex, status, "{\"status\":" + status + ",\"detail\":\"" + jsonEscape(detail) + "\"}");
    }

    private static void appendErr(StringBuilder sb, String field, String msg) {
        if (!sb.isEmpty()) {
            sb.append(',');
        }
        sb.append('"').append(field).append("\":[\"").append(msg).append("\"]");
    }

    private static boolean hasQueryParam(String query, String key, String expectedValue) {
        if (query == null || query.isEmpty()) {
            return false;
        }
        for (String pair : query.split("&")) {
            int eq = pair.indexOf('=');
            if (eq < 0) continue;
            String k = URLDecoder.decode(pair.substring(0, eq), StandardCharsets.UTF_8);
            String v = URLDecoder.decode(pair.substring(eq + 1), StandardCharsets.UTF_8);
            if (key.equals(k) && expectedValue.equals(v)) {
                return true;
            }
        }
        return false;
    }

    private static String toHex(byte[] bytes) {
        char[] out = new char[bytes.length * 2];
        for (int i = 0; i < bytes.length; i++) {
            int v = bytes[i] & 0xFF;
            out[i * 2] = HEX[v >>> 4];
            out[i * 2 + 1] = HEX[v & 0x0F];
        }
        return new String(out);
    }

    private static String jsonEscape(String s) {
        StringBuilder sb = new StringBuilder(s.length() + 8);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"' -> sb.append("\\\"");
                case '\\' -> sb.append("\\\\");
                case '\b' -> sb.append("\\b");
                case '\f' -> sb.append("\\f");
                case '\n' -> sb.append("\\n");
                case '\r' -> sb.append("\\r");
                case '\t' -> sb.append("\\t");
                default -> {
                    if (c < 0x20) {
                        sb.append(String.format("\\u%04x", (int) c));
                    } else {
                        sb.append(c);
                    }
                }
            }
        }
        return sb.toString();
    }

    private static int parseEnvInt(String name, int fallback, int min, int max) {
        String raw = System.getenv(name);
        if (raw == null || raw.isBlank()) {
            return fallback;
        }
        try {
            int v = Integer.parseInt(raw.trim());
            return Math.max(min, Math.min(max, v));
        } catch (NumberFormatException ignored) {
            return fallback;
        }
    }

    // Minimal strict parser for flat JSON objects (string, integer, boolean, null values).
    private static Map<String, Object> parseFlatJsonObject(String input) {
        JsonParser p = new JsonParser(input);
        Map<String, Object> map = p.parseObject();
        p.skipWs();
        if (!p.eof()) {
            throw new IllegalArgumentException("Trailing characters");
        }
        return map;
    }

    private static final class JsonParser {
        private final String s;
        private int i;

        JsonParser(String s) {
            this.s = s;
        }

        boolean eof() {
            return i >= s.length();
        }

        void skipWs() {
            while (i < s.length()) {
                char c = s.charAt(i);
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n') i++;
                else break;
            }
        }

        Map<String, Object> parseObject() {
            skipWs();
            expect('{');
            Map<String, Object> map = new HashMap<>();
            skipWs();
            if (peek('}')) {
                i++;
                return map;
            }
            while (true) {
                skipWs();
                String key = parseString();
                skipWs();
                expect(':');
                skipWs();
                Object val = parseValue();
                map.put(key, val);
                skipWs();
                if (peek(',')) {
                    i++;
                } else if (peek('}')) {
                    i++;
                    return map;
                } else {
                    throw new IllegalArgumentException("Expected ',' or '}'");
                }
            }
        }

        private Object parseValue() {
            if (eof()) throw new IllegalArgumentException("Unexpected EOF");
            char c = s.charAt(i);
            if (c == '"') return parseString();
            if (c == '-' || (c >= '0' && c <= '9')) return parseLong();
            if (s.startsWith("true", i)) { i += 4; return Boolean.TRUE; }
            if (s.startsWith("false", i)) { i += 5; return Boolean.FALSE; }
            if (s.startsWith("null", i)) { i += 4; return null; }
            throw new IllegalArgumentException("Unsupported JSON value");
        }

        private String parseString() {
            expect('"');
            StringBuilder sb = new StringBuilder();
            while (!eof()) {
                char c = s.charAt(i++);
                if (c == '"') return sb.toString();
                if (c == '\\') {
                    if (eof()) throw new IllegalArgumentException("Unterminated escape");
                    char esc = s.charAt(i++);
                    switch (esc) {
                        case '"' -> sb.append('"');
                        case '\\' -> sb.append('\\');
                        case '/' -> sb.append('/');
                        case 'b' -> sb.append('\b');
                        case 'f' -> sb.append('\f');
                        case 'n' -> sb.append('\n');
                        case 'r' -> sb.append('\r');
                        case 't' -> sb.append('\t');
                        case 'u' -> {
                            if (i + 4 > s.length()) throw new IllegalArgumentException("Bad unicode escape");
                            int code = Integer.parseInt(s.substring(i, i + 4), 16);
                            sb.append((char) code);
                            i += 4;
                        }
                        default -> throw new IllegalArgumentException("Invalid escape");
                    }
                } else {
                    sb.append(c);
                }
            }
            throw new IllegalArgumentException("Unterminated string");
        }

        private Long parseLong() {
            int start = i;
            if (peek('-')) i++;
            while (!eof() && s.charAt(i) >= '0' && s.charAt(i) <= '9') i++;
            if (i == start || (i == start + 1 && s.charAt(start) == '-')) {
                throw new IllegalArgumentException("Invalid number");
            }
            return Long.parseLong(s.substring(start, i));
        }

        private boolean peek(char c) {
            return !eof() && s.charAt(i) == c;
        }

        private void expect(char c) {
            if (eof() || s.charAt(i) != c) {
                throw new IllegalArgumentException("Expected " + c);
            }
            i++;
        }
    }
}
