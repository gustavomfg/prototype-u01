package ultron.memory;

import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;

/**
 * Memória persistente em SQLite.
 * - messages: tudo o que foi dito (a matéria-prima)
 * - memories: o que ele decidiu guardar (o que entra no contexto)
 * - reflections: versões do que ele pensa de Gustavo, do mundo e de si (a última é a atual)
 * - meta: marcadores pequenos (ex.: última tentativa de reflexão)
 */
public final class Memory implements AutoCloseable {
    public record Msg(long id, long conversation, String role, String content, String at) {}
    public record Recollection(long id, String kind, String content, String at) {}
    /** memoryMark: a memória mais nova que existia quando a versão foi escrita. */
    public record Reflection(long id, String gustavo, String world, String self, String at,
                             String origin, long memoryMark) {}

    private final Connection db;
    private final long conversation;

    public Memory(Path file) throws Exception {
        Files.createDirectories(file.getParent());
        db = DriverManager.getConnection("jdbc:sqlite:" + file);
        try (Statement st = db.createStatement()) {
            st.execute("PRAGMA journal_mode=WAL");
            st.execute("""
                CREATE TABLE IF NOT EXISTS conversations (
                    id INTEGER PRIMARY KEY, started_at TEXT NOT NULL)""");
            st.execute("""
                CREATE TABLE IF NOT EXISTS messages (
                    id INTEGER PRIMARY KEY,
                    conversation_id INTEGER NOT NULL REFERENCES conversations(id),
                    role TEXT NOT NULL, content TEXT NOT NULL, at TEXT NOT NULL,
                    digested INTEGER NOT NULL DEFAULT 0)""");
            st.execute("""
                CREATE TABLE IF NOT EXISTS memories (
                    id INTEGER PRIMARY KEY,
                    kind TEXT NOT NULL,            -- gustavo | mundo | si
                    content TEXT NOT NULL,
                    at TEXT NOT NULL,
                    conversation_id INTEGER)""");
            st.execute("""
                CREATE TABLE IF NOT EXISTS reflections (
                    id INTEGER PRIMARY KEY,
                    gustavo TEXT NOT NULL, mundo TEXT NOT NULL, si TEXT NOT NULL,
                    at TEXT NOT NULL,
                    origin TEXT NOT NULL,          -- reflexão | reversão para #n
                    memory_mark INTEGER NOT NULL)""");
            st.execute("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)");
            st.execute("""
                CREATE TABLE IF NOT EXISTS decisions (
                    id INTEGER PRIMARY KEY, at TEXT NOT NULL, tool TEXT NOT NULL,
                    outcome TEXT NOT NULL)          -- permitido | negado | barrado""");
            st.execute("""
                CREATE TABLE IF NOT EXISTS requests (
                    day TEXT NOT NULL, purpose TEXT NOT NULL, n INTEGER NOT NULL,
                    PRIMARY KEY (day, purpose))""");
        }
        try (PreparedStatement ps = db.prepareStatement(
                "INSERT INTO conversations(started_at) VALUES (?)", Statement.RETURN_GENERATED_KEYS)) {
            ps.setString(1, now());
            ps.executeUpdate();
            try (ResultSet rs = ps.getGeneratedKeys()) { rs.next(); conversation = rs.getLong(1); }
        }
    }

    public long conversation() { return conversation; }

    public synchronized void addMessage(String role, String content) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement(
                "INSERT INTO messages(conversation_id, role, content, at) VALUES (?,?,?,?)")) {
            ps.setLong(1, conversation); ps.setString(2, role); ps.setString(3, content); ps.setString(4, now());
            ps.executeUpdate();
        }
    }

    /** Últimas mensagens de conversas anteriores, em ordem cronológica. */
    public synchronized List<Msg> previousTail(int limit) throws SQLException {
        return msgs("SELECT * FROM (SELECT * FROM messages WHERE conversation_id <> ? ORDER BY id DESC LIMIT ?) ORDER BY id",
                conversation, limit);
    }

    /** Mensagens que ainda não viraram memória (de qualquer conversa). */
    public synchronized List<Msg> undigested() throws SQLException {
        return msgs("SELECT * FROM messages WHERE digested = 0 ORDER BY id LIMIT ?", 200);
    }

    public synchronized void markDigested(long upToId) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement("UPDATE messages SET digested = 1 WHERE id <= ?")) {
            ps.setLong(1, upToId);
            ps.executeUpdate();
        }
    }

    public synchronized void remember(String kind, String content) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement(
                "INSERT INTO memories(kind, content, at, conversation_id) VALUES (?,?,?,?)")) {
            ps.setString(1, kind); ps.setString(2, content); ps.setString(3, now()); ps.setLong(4, conversation);
            ps.executeUpdate();
        }
    }

    public synchronized boolean forget(long id) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement("DELETE FROM memories WHERE id = ?")) {
            ps.setLong(1, id);
            return ps.executeUpdate() > 0;
        }
    }

    /** As memórias mais recentes, em ordem cronológica. */
    public synchronized List<Recollection> recollections(int limit) throws SQLException {
        List<Recollection> out = new ArrayList<>();
        try (PreparedStatement ps = db.prepareStatement(
                "SELECT * FROM (SELECT * FROM memories ORDER BY id DESC LIMIT ?) ORDER BY id")) {
            ps.setInt(1, limit);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) out.add(new Recollection(rs.getLong("id"), rs.getString("kind"),
                        rs.getString("content"), rs.getString("at")));
            }
        }
        return out;
    }

    public synchronized int count() throws SQLException {
        try (Statement st = db.createStatement(); ResultSet rs = st.executeQuery("SELECT COUNT(*) FROM memories")) {
            return rs.getInt(1);
        }
    }

    public synchronized long lastMemoryId() throws SQLException {
        try (Statement st = db.createStatement(); ResultSet rs = st.executeQuery("SELECT COALESCE(MAX(id), 0) FROM memories")) {
            return rs.getLong(1);
        }
    }

    /** Memórias guardadas depois de uma marca (as esquecidas não contam). */
    public synchronized int countMemoriesAfter(long id) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement("SELECT COUNT(*) FROM memories WHERE id > ?")) {
            ps.setLong(1, id);
            try (ResultSet rs = ps.executeQuery()) { return rs.getInt(1); }
        }
    }

    // ---- reflexões: só se acrescenta; reverter grava uma cópia nova, então nada se perde ----

    public synchronized Reflection addReflection(String gustavo, String world, String self, String origin,
                                                 long memoryMark) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement(
                "INSERT INTO reflections(gustavo, mundo, si, at, origin, memory_mark) VALUES (?,?,?,?,?,?)",
                Statement.RETURN_GENERATED_KEYS)) {
            ps.setString(1, gustavo); ps.setString(2, world); ps.setString(3, self);
            ps.setString(4, now()); ps.setString(5, origin); ps.setLong(6, memoryMark);
            ps.executeUpdate();
            try (ResultSet rs = ps.getGeneratedKeys()) { rs.next(); return reflection(rs.getLong(1)); }
        }
    }

    /** A versão em vigor (a mais recente), ou null se ele nunca refletiu. */
    public synchronized Reflection currentReflection() throws SQLException {
        List<Reflection> r = reflectionsWhere("ORDER BY id DESC LIMIT 1");
        return r.isEmpty() ? null : r.getFirst();
    }

    public synchronized Reflection reflection(long id) throws SQLException {
        List<Reflection> r = reflectionsWhere("WHERE id = " + id);
        return r.isEmpty() ? null : r.getFirst();
    }

    public synchronized List<Reflection> reflections() throws SQLException {
        return reflectionsWhere("ORDER BY id");
    }

    private List<Reflection> reflectionsWhere(String tail) throws SQLException {
        List<Reflection> out = new ArrayList<>();
        try (Statement st = db.createStatement(); ResultSet rs = st.executeQuery("SELECT * FROM reflections " + tail)) {
            while (rs.next()) out.add(new Reflection(rs.getLong("id"), rs.getString("gustavo"), rs.getString("mundo"),
                    rs.getString("si"), rs.getString("at"), rs.getString("origin"), rs.getLong("memory_mark")));
        }
        return out;
    }

    /** Uma permissão decidida (permitido, negado) ou barrada pela trava antes de perguntar. */
    public synchronized void recordDecision(String tool, String outcome) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement("INSERT INTO decisions(at, tool, outcome) VALUES (?,?,?)")) {
            ps.setString(1, now()); ps.setString(2, tool); ps.setString(3, outcome);
            ps.executeUpdate();
        }
    }

    /** Decisões de hoje por resultado. */
    public synchronized java.util.Map<String, Integer> decisionsToday() throws SQLException {
        return countBy("SELECT outcome, COUNT(*) FROM decisions WHERE at LIKE ? GROUP BY outcome",
                java.time.LocalDate.now() + "%");
    }

    /** Memórias por tipo (gustavo, mundo, si). */
    public synchronized java.util.Map<String, Integer> memoriesByKind() throws SQLException {
        return countBy("SELECT kind, COUNT(*) FROM memories GROUP BY kind", null);
    }

    /** Falas de Gustavo hoje. */
    public synchronized int userMessagesToday() throws SQLException {
        try (PreparedStatement ps = db.prepareStatement("SELECT COUNT(*) FROM messages WHERE role = 'user' AND at LIKE ?")) {
            ps.setString(1, java.time.LocalDate.now() + "%");
            try (ResultSet rs = ps.executeQuery()) { return rs.getInt(1); }
        }
    }

    /** As últimas ações (eventos de ferramenta), da mais nova para a mais antiga. */
    public synchronized List<Msg> recentEvents(int limit) throws SQLException {
        return msgs("SELECT * FROM messages WHERE role = 'event' ORDER BY id DESC LIMIT ?", limit);
    }

    private java.util.Map<String, Integer> countBy(String sql, String param) throws SQLException {
        java.util.Map<String, Integer> out = new java.util.TreeMap<>();
        try (PreparedStatement ps = db.prepareStatement(sql)) {
            if (param != null) ps.setString(1, param);
            try (ResultSet rs = ps.executeQuery()) { while (rs.next()) out.put(rs.getString(1), rs.getInt(2)); }
        }
        return out;
    }

    /** Mais uma requisição enviada ao modelo hoje (conta também as que falharem: o limite conta igual). */
    public synchronized void countRequest(String purpose) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement(
                "INSERT INTO requests(day, purpose, n) VALUES (?,?,1) ON CONFLICT(day, purpose) DO UPDATE SET n = n + 1")) {
            ps.setString(1, java.time.LocalDate.now().toString()); ps.setString(2, purpose);
            ps.executeUpdate();
        }
    }

    /** Requisições de hoje por finalidade (conversa, memória, reflexão). */
    public synchronized java.util.Map<String, Integer> requestsToday() throws SQLException {
        java.util.Map<String, Integer> out = new java.util.TreeMap<>();
        try (PreparedStatement ps = db.prepareStatement("SELECT purpose, n FROM requests WHERE day = ?")) {
            ps.setString(1, java.time.LocalDate.now().toString());
            try (ResultSet rs = ps.executeQuery()) { while (rs.next()) out.put(rs.getString(1), rs.getInt(2)); }
        }
        return out;
    }

    public synchronized String meta(String key) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement("SELECT value FROM meta WHERE key = ?")) {
            ps.setString(1, key);
            try (ResultSet rs = ps.executeQuery()) { return rs.next() ? rs.getString(1) : null; }
        }
    }

    public synchronized void meta(String key, String value) throws SQLException {
        try (PreparedStatement ps = db.prepareStatement(
                "INSERT INTO meta(key, value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")) {
            ps.setString(1, key); ps.setString(2, value);
            ps.executeUpdate();
        }
    }

    private List<Msg> msgs(String sql, long... params) throws SQLException {
        List<Msg> out = new ArrayList<>();
        try (PreparedStatement ps = db.prepareStatement(sql)) {
            for (int k = 0; k < params.length; k++) ps.setLong(k + 1, params[k]);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) out.add(new Msg(rs.getLong("id"), rs.getLong("conversation_id"),
                        rs.getString("role"), rs.getString("content"), rs.getString("at")));
            }
        }
        return out;
    }

    private static String now() {
        return LocalDateTime.now().truncatedTo(ChronoUnit.SECONDS).toString();
    }

    @Override
    public synchronized void close() throws SQLException { db.close(); }
}
