import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * FastSun VO 只读查询。连接参数只从环境变量读取，不向 stdout 打印。
 */
public final class QueryVo {
    private QueryVo() {
    }

    public static void main(String[] args) throws Exception {
        System.setOut(new java.io.PrintStream(System.out, true, StandardCharsets.UTF_8));
        String mode = arg(args, "--mode", "family").toLowerCase(Locale.ROOT);
        String viewCode = arg(args, "--view-code", "");
        String appId = arg(args, "--app-id", "");
        List<String> tables = csvArg(args, "--tables");
        boolean isSchemaMode = "schema".equals(mode);
        if (isSchemaMode) {
            if (tables.isEmpty()) {
                fail("schema mode requires --tables");
            }
            for (String table : tables) {
                if (!table.matches("[A-Za-z0-9_]+")) {
                    fail("invalid table name: " + table);
                }
            }
        } else {
            if (appId.isBlank()) {
                fail("missing --app-id; confirm the VO application ID and pass it explicitly");
            }
            if (viewCode.isBlank()) {
                fail("missing --view-code");
            }
        }
        String url = requiredEnv("VO_READER_URL");
        String user = requiredEnv("VO_READER_USER");
        String password = env("VO_READER_PASSWORD");
        boolean includeCopies = boolArg(args, "--include-copies");
        boolean includeEditOption = boolArg(args, "--include-edit-option");
        List<String> properties = csvArg(args, "--properties");

        DriverManager.setLoginTimeout(8);
        try (Connection conn = DriverManager.getConnection(url, user, password)) {
            conn.setReadOnly(true);
            conn.setAutoCommit(true);
            if ("family".equals(mode)) {
                printFamily(conn, appId, viewCode);
            } else if ("columns".equals(mode) || "fields".equals(mode)) {
                if ("fields".equals(mode) && properties.isEmpty()) {
                    fail("fields mode requires --properties");
                }
                printColumns(conn, appId, viewCode, includeCopies, includeEditOption, properties);
            } else if (isSchemaMode) {
                printSchema(conn, tables);
            } else {
                fail("unknown mode: " + mode);
            }
        } catch (SQLException ex) {
            fail(shortSqlError(ex));
        }
    }

    private static void printFamily(Connection conn, String appId, String viewCode) throws SQLException {
        String source = resolveSource(conn, appId, viewCode);
        if (source == null) {
            fail("view not found: " + viewCode);
        }
        String sql = "SELECT VIEW_CODE, VIEW_ALIAS, CLASS_NAME, TABLE_NAME, CASE WHEN IFNULL(REAL_TAG,0)=1 THEN 'copy' ELSE 'source' END AS KIND, REAL_TAG, REAL_CODE, UPDATE_VIEW_CODE, APP_ID, METADATA_TYPE "
                + "FROM tb_view_metadata "
                + "WHERE IFNULL(IS_DELETED,0)=0 AND APP_ID=? AND (VIEW_CODE=? OR REAL_CODE=?) "
                + "ORDER BY CASE WHEN VIEW_CODE=? THEN 0 ELSE 1 END, VIEW_CODE";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setQueryTimeout(15);
            ps.setString(1, appId);
            ps.setString(2, source);
            ps.setString(3, source);
            ps.setString(4, source);
            printTsv(ps.executeQuery(), source);
        }
    }

    private static void printColumns(Connection conn, String appId, String viewCode, boolean includeCopies,
            boolean includeEditOption, List<String> properties) throws SQLException {
        String source = resolveSource(conn, appId, viewCode);
        if (source == null) {
            fail("view not found: " + viewCode);
        }
        Set<String> codes = new LinkedHashSet<>();
        if (includeCopies) {
            codes.addAll(familyCodes(conn, appId, source));
        } else {
            codes.add(viewCode);
        }
        StringBuilder sql = new StringBuilder();
        sql.append("SELECT m.VIEW_CODE, m.VIEW_ALIAS, CASE WHEN IFNULL(m.REAL_TAG,0)=1 THEN 'copy' ELSE 'source' END AS KIND, ");
        sql.append("c.ENTITY_PROPERTY, c.COLUMN_LABEL, c.COLUMN_FIELD, c.EDIT_TYPE, ");
        sql.append("c.EDIT_VISIBLE, c.QUERY_VISIBLE, c.READ_ONLY, c.EDIT_REQUIRED, c.COLUMN_INDEX");
        if (includeEditOption) {
            sql.append(", c.EDIT_OPETION");
        }
        sql.append(" FROM tb_view_metadata m JOIN tb_view_column c ON c.COLUMN_METADATA=m.ID ");
        sql.append("WHERE IFNULL(m.IS_DELETED,0)=0 AND IFNULL(c.IS_DELETED,0)=0 AND m.APP_ID=? AND m.VIEW_CODE IN (");
        for (int i = 0; i < codes.size(); i++) {
            if (i > 0) {
                sql.append(',');
            }
            sql.append('?');
        }
        sql.append(')');
        if (!properties.isEmpty()) {
            sql.append(" AND c.ENTITY_PROPERTY IN (");
            for (int i = 0; i < properties.size(); i++) {
                if (i > 0) {
                    sql.append(',');
                }
                sql.append('?');
            }
            sql.append(')');
        }
        sql.append(" ORDER BY m.VIEW_CODE, c.COLUMN_INDEX, c.ENTITY_PROPERTY");
        try (PreparedStatement ps = conn.prepareStatement(sql.toString())) {
            ps.setQueryTimeout(15);
            int idx = 1;
            ps.setString(idx++, appId);
            for (String code : codes) {
                ps.setString(idx++, code);
            }
            for (String property : properties) {
                ps.setString(idx++, property);
            }
            printTsv(ps.executeQuery(), source);
        }
    }

    private static String resolveSource(Connection conn, String appId, String viewCode) throws SQLException {
        String sql = "SELECT VIEW_CODE, REAL_TAG, REAL_CODE FROM tb_view_metadata "
                + "WHERE IFNULL(IS_DELETED,0)=0 AND APP_ID=? AND VIEW_CODE=? LIMIT 1";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setQueryTimeout(15);
            ps.setString(1, appId);
            ps.setString(2, viewCode);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                String realCode = rs.getString("REAL_CODE");
                int realTag = rs.getInt("REAL_TAG");
                if (realTag == 1 && realCode != null && !realCode.isBlank()) {
                    return realCode;
                }
                return rs.getString("VIEW_CODE");
            }
        }
    }

    private static List<String> familyCodes(Connection conn, String appId, String source) throws SQLException {
        List<String> codes = new ArrayList<>();
        String sql = "SELECT VIEW_CODE FROM tb_view_metadata "
                + "WHERE IFNULL(IS_DELETED,0)=0 AND APP_ID=? AND (VIEW_CODE=? OR REAL_CODE=?) ORDER BY VIEW_CODE";
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setQueryTimeout(15);
            ps.setString(1, appId);
            ps.setString(2, source);
            ps.setString(3, source);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    codes.add(rs.getString(1));
                }
            }
        }
        return codes;
    }

    /**
     * 只读查询目标物理表的表级基线、完整列清单与索引信息（information_schema），
     * 供生成 DDL/DML/VO SQL 前核对真实列名、类型、排序规则与安全更新条件。
     */
    private static void printSchema(Connection conn, List<String> tables) throws SQLException {
        String placeholders = placeholders(tables.size());
        Set<String> foundTables = new LinkedHashSet<>();

        String tableSql = "SELECT TABLE_NAME, ENGINE, TABLE_COLLATION, TABLE_COMMENT "
                + "FROM information_schema.TABLES "
                + "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (" + placeholders + ") "
                + "ORDER BY TABLE_NAME";
        try (PreparedStatement ps = conn.prepareStatement(tableSql)) {
            ps.setQueryTimeout(15);
            bindStrings(ps, tables);
            try (ResultSet rs = ps.executeQuery()) {
                printTsvCaptureFirstCol(rs, "schema:tables", foundTables);
            }
        }

        List<String> missing = new ArrayList<>();
        for (String table : tables) {
            boolean matched = false;
            for (String found : foundTables) {
                if (found.equalsIgnoreCase(table)) {
                    matched = true;
                    break;
                }
            }
            if (!matched) {
                missing.add(table);
            }
        }
        if (!missing.isEmpty()) {
            System.out.println("# missing_tables=" + String.join(",", missing));
        }

        String columnSql = "SELECT TABLE_NAME, ORDINAL_POSITION, COLUMN_NAME, COLUMN_TYPE, "
                + "CHARACTER_SET_NAME, COLLATION_NAME, IS_NULLABLE, COLUMN_DEFAULT, COLUMN_KEY, EXTRA, COLUMN_COMMENT "
                + "FROM information_schema.COLUMNS "
                + "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (" + placeholders + ") "
                + "ORDER BY TABLE_NAME, ORDINAL_POSITION";
        try (PreparedStatement ps = conn.prepareStatement(columnSql)) {
            ps.setQueryTimeout(15);
            bindStrings(ps, tables);
            try (ResultSet rs = ps.executeQuery()) {
                printTsv(rs, "schema:columns");
            }
        }

        String indexSql = "SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, SEQ_IN_INDEX, COLUMN_NAME "
                + "FROM information_schema.STATISTICS "
                + "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (" + placeholders + ") "
                + "ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX";
        try (PreparedStatement ps = conn.prepareStatement(indexSql)) {
            ps.setQueryTimeout(15);
            bindStrings(ps, tables);
            try (ResultSet rs = ps.executeQuery()) {
                printTsv(rs, "schema:indexes");
            }
        }
    }

    private static String placeholders(int count) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < count; i++) {
            if (i > 0) {
                sb.append(',');
            }
            sb.append('?');
        }
        return sb.toString();
    }

    private static void bindStrings(PreparedStatement ps, List<String> values) throws SQLException {
        for (int i = 0; i < values.size(); i++) {
            ps.setString(i + 1, values.get(i));
        }
    }

    private static void printTsvCaptureFirstCol(ResultSet rs, String source, Set<String> firstColValues) throws SQLException {
        ResultSetMetaData md = rs.getMetaData();
        int n = md.getColumnCount();
        System.out.println("# source=" + source);
        StringBuilder header = new StringBuilder();
        for (int i = 1; i <= n; i++) {
            if (i > 1) {
                header.append('\t');
            }
            header.append(md.getColumnLabel(i));
        }
        System.out.println(header);
        int rows = 0;
        while (rs.next()) {
            rows++;
            StringBuilder line = new StringBuilder();
            for (int i = 1; i <= n; i++) {
                if (i > 1) {
                    line.append('\t');
                }
                String value = rs.getString(i);
                if (i == 1 && value != null) {
                    firstColValues.add(value);
                }
                if (value != null) {
                    line.append(value.replace('\t', ' ').replace('\r', ' ').replace('\n', ' '));
                }
            }
            System.out.println(line);
        }
        System.out.println("# rows=" + rows);
    }

    private static void printTsv(ResultSet rs, String source) throws SQLException {
        ResultSetMetaData md = rs.getMetaData();
        int n = md.getColumnCount();
        System.out.println("# source=" + source);
        StringBuilder header = new StringBuilder();
        for (int i = 1; i <= n; i++) {
            if (i > 1) {
                header.append('\t');
            }
            header.append(md.getColumnLabel(i));
        }
        System.out.println(header);
        int rows = 0;
        while (rs.next()) {
            rows++;
            StringBuilder line = new StringBuilder();
            for (int i = 1; i <= n; i++) {
                if (i > 1) {
                    line.append('\t');
                }
                String value = rs.getString(i);
                if (value != null) {
                    line.append(value.replace('\t', ' ').replace('\r', ' ').replace('\n', ' '));
                }
            }
            System.out.println(line);
        }
        System.out.println("# rows=" + rows);
    }

    private static String requiredEnv(String name) {
        String value = env(name);
        if (value == null || value.isBlank()) {
            fail("missing env " + name);
        }
        return value;
    }

    private static String env(String name) {
        String value = System.getenv(name);
        return value == null ? "" : value;
    }

    private static String arg(String[] args, String key, String fallback) {
        for (int i = 0; i < args.length - 1; i++) {
            if (key.equals(args[i])) {
                return args[i + 1];
            }
        }
        return fallback;
    }

    private static boolean boolArg(String[] args, String key) {
        for (String arg : args) {
            if (key.equals(arg)) {
                return true;
            }
        }
        return false;
    }

    private static List<String> csvArg(String[] args, String key) {
        List<String> values = new ArrayList<>();
        String raw = arg(args, key, "");
        if (raw.isBlank()) {
            return values;
        }
        for (String item : raw.split(",")) {
            String trimmed = item.trim();
            if (!trimmed.isEmpty()) {
                values.add(trimmed);
            }
        }
        return values;
    }

    private static String shortSqlError(SQLException ex) {
        String message = ex.getMessage();
        if (message == null || message.isBlank()) {
            return "database query failed";
        }
        return message.replaceAll("(?i)jdbc:[^\\s]+", "[jdbc]").replaceAll("(?i)password=[^\\s;]+", "password=[redacted]");
    }

    private static void fail(String message) {
        System.err.println(message);
        System.exit(2);
    }
}
