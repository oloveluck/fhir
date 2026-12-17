// Oracle.java — the IG Publisher's own markdown, asked at test time: each case of a corpus (a JSON
// array of {name, text, ...}) is given to org.hl7.fhir.utilities.MarkDownProcessor (dialect
// COMMON_MARK) from the publisher's jar, and its answers are written back into the corpus: `process`
// (what process(text, "") answers) and `safe` (markdownToSafeHtml(text)). It decides nothing.
//
//   javac -cp publisher.jar -d <dir> Oracle.java
//   java -cp publisher.jar:<dir> Oracle corpus.json
import com.google.gson.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import org.hl7.fhir.utilities.MarkDownProcessor;

public class Oracle {
  public static void main(String[] args) throws Exception {
    Path p = Paths.get(args[0]);
    JsonArray cases = JsonParser.parseString(new String(Files.readAllBytes(p), StandardCharsets.UTF_8)).getAsJsonArray();
    MarkDownProcessor md = new MarkDownProcessor(MarkDownProcessor.Dialect.COMMON_MARK);
    for (JsonElement e : cases) {
      JsonObject c = e.getAsJsonObject();
      String text = c.get("text").getAsString();
      c.addProperty("process", md.process(text, ""));
      c.addProperty("safe", MarkDownProcessor.markdownToSafeHtml(text));
    }
    Gson gson = new GsonBuilder().setPrettyPrinting().disableHtmlEscaping().create();
    Files.write(p, (gson.toJson(cases) + "\n").getBytes(StandardCharsets.UTF_8));
  }
}
