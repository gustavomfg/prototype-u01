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
 */
public final class Memory implements AutoCloseable {
    public record Msg(long id, long conversation, String role, String content, String at) {}
    public record Recollection(long id, String kind, String content, String at) {}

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
