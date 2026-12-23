import java.net.URI;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import javax.tools.Diagnostic;
import javax.tools.DiagnosticCollector;
import javax.tools.JavaCompiler;
import javax.tools.JavaFileObject;
import javax.tools.SimpleJavaFileObject;
import javax.tools.ToolProvider;

/** JDK-only synthetic diagnostic experiment. Never emits javac messages or codes. */
public final class JavacDiagnosticCollectorProbe {
    private static final String PROBE_SOURCE =
            "final class Probe {\n  MissingOne a; MissingTwo b;\n}";
    private static final String AUX_SOURCE =
            "final class ProbeAux {\n  MissingThree c;\n}";
    private static final Map<String, Long> SOURCE_LINE_COUNTS = Map.of(
            "/Probe.java", (long) PROBE_SOURCE.split("\\n", -1).length,
            "/ProbeAux.java", (long) AUX_SOURCE.split("\\n", -1).length);
    private static final Map<String, String> SOURCE_LABELS = Map.of(
            "/Probe.java", "Probe.java", "/ProbeAux.java", "ProbeAux.java");

    private static final class FixedSource extends SimpleJavaFileObject {
        private final String text;

        FixedSource(String fixedName, String text) {
            super(URI.create("string:///" + fixedName), Kind.SOURCE);
            this.text = text;
        }

        @Override
        public CharSequence getCharContent(boolean ignoreEncodingErrors) {
            return text;
        }
    }

    private static String category(Diagnostic.Kind kind) {
        switch (kind) {
            case ERROR: return "ERROR";
            case WARNING:
            case MANDATORY_WARNING: return "WARNING";
            case NOTE: return "NOTE";
            default: return "OTHER";
        }
    }

    /** Null means the source is not one of the two fixed fixtures. */
    static String sanitize(String sourcePath, long line, Diagnostic.Kind kind) {
        String source = SOURCE_LABELS.get(sourcePath);
        if (source == null) return null;
        long count = SOURCE_LINE_COUNTS.get(sourcePath);
        String safeLine = (line >= 1 && line <= count) ? Long.toString(line) : "none";
        return "source=" + source + " line=" + safeLine + " category=" + category(kind);
    }

    private static void require(boolean condition) {
        if (!condition) throw new IllegalStateException("synthetic_check_failed");
    }

    public static void main(String[] args) {
        if (args.length != 0) {
            System.out.println("FAIL input_rejected");
            System.exit(2);
        }
        // Adversarial values exercise the sanitizer without ever being printed.
        require(sanitize("/tmp/ATTACK\n::error", 2, Diagnostic.Kind.ERROR) == null);
        require(sanitize("/Probe.java", 0, Diagnostic.Kind.ERROR)
                .equals("source=Probe.java line=none category=ERROR"));
        require(sanitize("/ProbeAux.java", Long.MAX_VALUE, Diagnostic.Kind.OTHER)
                .equals("source=ProbeAux.java line=none category=OTHER"));

        JavaCompiler compiler = ToolProvider.getSystemJavaCompiler();
        if (compiler == null) {
            System.out.println("FAIL compiler_unavailable");
            System.exit(3);
        }
        DiagnosticCollector<JavaFileObject> collector = new DiagnosticCollector<>();
        List<JavaFileObject> sources = List.of(
                new FixedSource("Probe.java", PROBE_SOURCE),
                new FixedSource("ProbeAux.java", AUX_SOURCE));
        boolean success = compiler.getTask(
                new java.io.PrintWriter(new java.io.StringWriter()), null, collector,
                List.of("-proc:none"), null, sources).call();
        List<String> safe = new ArrayList<>();
        for (Diagnostic<? extends JavaFileObject> diagnostic : collector.getDiagnostics()) {
            if (diagnostic.getKind() != Diagnostic.Kind.ERROR) continue;
            JavaFileObject source = diagnostic.getSource();
            if (source == null) continue;
            String row = sanitize(source.toUri().getPath(), diagnostic.getLineNumber(), diagnostic.getKind());
            if (row != null) safe.add(row);
        }
        require(!success && safe.size() == 3);
        require(safe.stream().filter(s -> s.equals("source=Probe.java line=2 category=ERROR")).count() == 2);
        require(safe.stream().filter(s -> s.equals("source=ProbeAux.java line=2 category=ERROR")).count() == 1);
        System.out.println("PASS diagnostics=3");
        for (String row : safe) System.out.println(row);
    }
}
