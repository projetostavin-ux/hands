import java.io.IOException;
import java.io.OutputStream;
import java.io.PrintStream;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import javax.tools.Diagnostic;
import javax.tools.DiagnosticCollector;
import javax.tools.JavaCompiler;
import javax.tools.JavaFileObject;
import javax.tools.SimpleJavaFileObject;
import javax.tools.StandardJavaFileManager;
import javax.tools.ToolProvider;

/** Compiles only the prepared API-31 probe sources and emits bounded safe facts. */
public final class RealAndroidJavacDiagnosticProbe {
    private static final int MAX_VISIBLE = 24;
    private static final String INSTRUMENTATION = "ProbeInstrumentation.java";
    private static final String ACTIVITY = "ProbeActivity.java";
    // Only fixed phase labels may appear in failure output.
    private static String phase = "input_validation";

    private static final class SourceInfo {
        final String label;
        final String[] lines;

        SourceInfo(String label, String text) {
            this.label = label;
            this.lines = text.split("\\n", -1);
        }
    }

    private static final class TestSource extends SimpleJavaFileObject {
        TestSource(String uri) {
            super(URI.create(uri), Kind.SOURCE);
        }

        @Override
        public CharSequence getCharContent(boolean ignoreEncodingErrors) {
            return "class SafeTest { int value; }";
        }
    }

    private static String category(Diagnostic.Kind kind, String privateCode) {
        if (kind == Diagnostic.Kind.ERROR) {
            if (privateCode.startsWith("compiler.err.cant.resolve")) return "SYMBOL_NOT_FOUND";
            if (privateCode.startsWith("compiler.err.doesnt.exist")) return "MISSING_TYPE";
            if (privateCode.startsWith("compiler.err.prob.found.req")) return "TYPE_MISMATCH";
            if (privateCode.startsWith("compiler.err.expected")
                    || privateCode.startsWith("compiler.err.illegal.start")) return "SYNTAX";
            return "ERROR";
        }
        if (kind == Diagnostic.Kind.WARNING || kind == Diagnostic.Kind.MANDATORY_WARNING) return "WARNING";
        if (kind == Diagnostic.Kind.NOTE) return "NOTE";
        return "OTHER";
    }

    /** Return null unless URI, line, and column all map inside one fixed source. */
    static String sanitize(String sourceUri, long line, long column, Diagnostic.Kind kind,
                           String privateCode, Map<String, SourceInfo> knownSources) {
        if (sourceUri == null || kind == null || privateCode == null || knownSources == null) return null;
        final String normalized;
        try {
            normalized = URI.create(sourceUri).normalize().toString();
        } catch (RuntimeException invalidUri) {
            return null;
        }
        SourceInfo source = knownSources.get(normalized);
        if (source == null || line < 1 || line > source.lines.length) return null;
        String textLine = source.lines[(int) line - 1];
        // javac positions are one-based. Do not report EOF/unknown columns.
        if (column < 1 || column > textLine.length()) return null;
        return "RESULT source=" + source.label + " line=" + line + " column=" + column
                + " category=" + category(kind, privateCode);
    }

    private static boolean[] candidateMatches(String privateMessage) {
        return new boolean[] {
                privateMessage.contains("LambdaMetafactory"),
                privateMessage.contains("dismiss"),
                containsWord(privateMessage, "p")
        };
    }

    private static boolean containsWord(String text, String candidate) {
        int at = text.indexOf(candidate);
        while (at >= 0) {
            int end = at + candidate.length();
            boolean left = at == 0 || !Character.isJavaIdentifierPart(text.charAt(at - 1));
            boolean right = end == text.length() || !Character.isJavaIdentifierPart(text.charAt(end));
            if (left && right) return true;
            at = text.indexOf(candidate, at + 1);
        }
        return false;
    }

    private static long cappedIncrement(long value) {
        return value >= MAX_VISIBLE ? MAX_VISIBLE + 1L : value + 1L;
    }

    private static String countLabel(long count) {
        return count > MAX_VISIBLE ? MAX_VISIBLE + "+" : Long.toString(count);
    }

    private static void selfTest() throws Exception {
        Map<String, SourceInfo> known = new HashMap<>();
        known.put("string:///ProbeInstrumentation.java", new SourceInfo(INSTRUMENTATION, "abc\nxyz"));
        known.put("string:///ProbeActivity.java", new SourceInfo(ACTIVITY, "hello"));
        if (sanitize("string:///Unknown.java", 1, 1, Diagnostic.Kind.ERROR,
                "compiler.err.cant.resolve", known) != null) throw new IllegalStateException();
        if (sanitize("string:///ProbeActivity.java", Diagnostic.NOPOS, Diagnostic.NOPOS,
                Diagnostic.Kind.ERROR, "compiler.err.cant.resolve", known) != null) throw new IllegalStateException();
        if (sanitize("string:///ProbeInstrumentation.java", 1, 0, Diagnostic.Kind.ERROR,
                "compiler.err.cant.resolve", known) != null) throw new IllegalStateException();
        if (sanitize("string:///ProbeInstrumentation.java", 3, 1, Diagnostic.Kind.ERROR,
                "compiler.err.cant.resolve", known) != null) throw new IllegalStateException();
        String safe = sanitize("string:///ProbeInstrumentation.java", 2, 2, Diagnostic.Kind.ERROR,
                "compiler.err.cant.resolve", known);
        if (!"RESULT source=ProbeInstrumentation.java line=2 column=2 category=SYMBOL_NOT_FOUND".equals(safe)) {
            throw new IllegalStateException();
        }
        String unknownCategory = sanitize("string:///ProbeActivity.java", 1, 1, Diagnostic.Kind.ERROR,
                "ATTACK\n::error", known);
        if (!"RESULT source=ProbeActivity.java line=1 column=1 category=ERROR".equals(unknownCategory)) {
            throw new IllegalStateException();
        }
        boolean[] candidates = candidateMatches("LambdaMetafactory dismiss variable p");
        if (!candidates[0] || !candidates[1] || !candidates[2]
                || containsWord("application pvalue", "p")) throw new IllegalStateException();
    }

    private static String labelFor(Path path) {
        String name = path.getFileName().toString();
        if (INSTRUMENTATION.equals(name)) return INSTRUMENTATION;
        if (ACTIVITY.equals(name)) return ACTIVITY;
        return null;
    }

    private static void run(Path instrumentation, Path activity, Path androidJar, Path classes,
                            Path lambdaStubs, boolean emitCandidateBooleans) throws Exception {
        phase = "source_validation";
        instrumentation = instrumentation.toRealPath();
        activity = activity.toRealPath();
        androidJar = androidJar.toRealPath();
        lambdaStubs = lambdaStubs.toRealPath();
        if (!INSTRUMENTATION.equals(labelFor(instrumentation)) || !ACTIVITY.equals(labelFor(activity))
                || instrumentation.equals(activity) || !instrumentation.getParent().equals(activity.getParent())
                || !"sources".equals(instrumentation.getParent().getFileName().toString())
                || !"android.jar".equals(androidJar.getFileName().toString())
                || androidJar.getParent() == null
                || !"android-31".equals(androidJar.getParent().getFileName().toString())
                || !Files.isRegularFile(androidJar)
                || !"core-lambda-stubs.jar".equals(lambdaStubs.getFileName().toString())
                || lambdaStubs.getParent() == null || lambdaStubs.getParent().getParent() == null
                || !"build-tools".equals(lambdaStubs.getParent().getParent().getFileName().toString())
                || !Files.isRegularFile(lambdaStubs)) throw new IllegalArgumentException();
        phase = "output_prepare";
        Files.createDirectories(classes);

        phase = "source_read";
        Map<String, SourceInfo> known = new HashMap<>();
        known.put(instrumentation.toUri().normalize().toString(),
                new SourceInfo(INSTRUMENTATION, Files.readString(instrumentation, StandardCharsets.UTF_8)));
        known.put(activity.toUri().normalize().toString(),
                new SourceInfo(ACTIVITY, Files.readString(activity, StandardCharsets.UTF_8)));

        phase = "compiler_setup";
        JavaCompiler compiler = ToolProvider.getSystemJavaCompiler();
        if (compiler == null) throw new IllegalStateException();
        DiagnosticCollector<JavaFileObject> collector = new DiagnosticCollector<>();
        StringWriter privateText = new StringWriter();
        boolean compiled;
        PrintStream oldOut = System.out;
        PrintStream oldErr = System.err;
        PrintStream discard = new PrintStream(OutputStream.nullOutputStream());
        phase = "compiler_invocation";
        try (StandardJavaFileManager manager = compiler.getStandardFileManager(collector, Locale.ROOT,
                StandardCharsets.UTF_8)) {
            Iterable<? extends JavaFileObject> units = manager.getJavaFileObjects(instrumentation, activity);
            List<String> options = List.of("-source", "8", "-target", "8", "-bootclasspath",
                    androidJar.toString() + System.getProperty("path.separator") + lambdaStubs.toString(),
                    "-proc:none", "-encoding", "UTF-8", "-d", classes.toString());
            try {
                System.setOut(discard);
                System.setErr(discard);
                compiled = Boolean.TRUE.equals(compiler.getTask(new PrintWriter(privateText), manager,
                        collector, options, null, units).call());
            } finally {
                System.setOut(oldOut);
                System.setErr(oldErr);
                discard.close();
            }
        }

        phase = "diagnostic_collection";
        List<String> visible = new ArrayList<>();
        boolean[] candidates = new boolean[3];
        long total = 0;
        long suppressed = 0;
        for (Diagnostic<? extends JavaFileObject> diagnostic : collector.getDiagnostics()) {
            // Compiler prose stays in memory; only fixed candidate booleans can escape.
            String privateMessage = diagnostic.getMessage(Locale.ROOT);
            boolean[] matches = candidateMatches(privateMessage);
            for (int i = 0; i < candidates.length; i++) candidates[i] |= matches[i];
            total = cappedIncrement(total);
            JavaFileObject source = diagnostic.getSource();
            String safe = source == null ? null : sanitize(source.toUri().toString(),
                    diagnostic.getLineNumber(), diagnostic.getColumnNumber(), diagnostic.getKind(),
                    diagnostic.getCode(), known);
            if (safe == null) {
                suppressed = cappedIncrement(suppressed);
            } else if (visible.size() < MAX_VISIBLE) {
                visible.add(safe);
            } else {
                suppressed = cappedIncrement(suppressed);
            }
        }
        phase = "safe_output";
        System.out.println("RESULT compile=" + (compiled ? "passed" : "failed")
                + " diagnostics=" + countLabel(total) + " visible=" + visible.size()
                + " suppressed=" + countLabel(suppressed));
        if (emitCandidateBooleans) {
            System.out.println("RESULT candidate=c1 matched=" + (candidates[0] ? "yes" : "no"));
            System.out.println("RESULT candidate=c2 matched=" + (candidates[1] ? "yes" : "no"));
            System.out.println("RESULT candidate=c3 matched=" + (candidates[2] ? "yes" : "no"));
        }
        for (String row : visible) System.out.println(row);
    }

    public static void main(String[] args) {
        if (args.length != 5 || !("baseline".equals(args[4]) || "variant".equals(args[4]))) {
            System.out.println("RESULT status=diagnostic_experiment_failed phase=input_validation");
            System.exit(2);
        }
        try {
            phase = "self_test";
            selfTest();
            phase = "source_validation";
            String configuredLambdaStubs = System.getenv("ANDROID_LAMBDA_STUBS");
            if (configuredLambdaStubs == null || configuredLambdaStubs.isEmpty()) {
                throw new IllegalStateException();
            }
            run(Path.of(args[0]), Path.of(args[1]), Path.of(args[2]), Path.of(args[3]),
                    Path.of(configuredLambdaStubs), "baseline".equals(args[4]));
        } catch (Throwable failure) {
            // Only the fixed phase marker escapes; never emit exception or compiler text.
            System.out.println("RESULT status=diagnostic_experiment_failed phase=" + phase);
            System.exit(3);
        }
    }
}
