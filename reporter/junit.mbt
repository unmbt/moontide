///|
fn xml_escape(s : String) -> String {
  let buf = StringBuilder()
  for i in 0..<s.length() {
    match s[i] {
      38 => buf.write_string("&amp;")
      60 => buf.write_string("&lt;")
      62 => buf.write_string("&gt;")
      34 => buf.write_string("&quot;")
      39 => buf.write_string("&apos;")
      c => buf.write_char(c.to_int().unsafe_to_char())
    }
  }
  buf.to_string()
}

///|
/// Render JUnit XML report for CI test viewers (`--report-junit`).
pub fn render_junit_xml(report : TestReport) -> String {
  let buf = StringBuilder()
  buf.write_string("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
  let total_sec = fmt_fixed2(report.elapsed_ms.to_double() / 1000.0)
  buf.write_string(
    "<testsuites tests=\"\{report.total_files}\" failures=\"\{report.failed_files}\" time=\"\{total_sec}\">\n",
  )
  buf.write_string(
    "  <testsuite name=\"moontide\" tests=\"\{report.total_files}\" failures=\"\{report.failed_files}\" time=\"\{total_sec}\">\n",
  )
  for f in report.files {
    let f_sec = fmt_fixed2(f.elapsed_ms.to_double() / 1000.0)
    let name = xml_escape(f.file)
    if f.passed {
      buf.write_string("    <testcase name=\"\{name}\" time=\"\{f_sec}\" />\n")
    } else {
      buf.write_string("    <testcase name=\"\{name}\" time=\"\{f_sec}\">\n")
      let msg_buf = StringBuilder()
      match f.error {
        Some(e) => {
          msg_buf.write_string(e)
          msg_buf.write_char('\n')
        }
        None => ()
      }
      for entry in f.entries {
        if !entry.status_matched {
          msg_buf.write_string(
            "entry #\{entry.entry_index + 1}: HTTP status/version mismatch\n",
          )
        }
        for a in entry.asserts {
          if !a.passed {
            msg_buf.write_string(
              "\{a.span.file}:\{a.span.line}:\{a.span.column} \{a.query_display}: expected \{a.expected_display}, got \{a.actual_display}\n",
            )
          }
        }
      }
      let details = xml_escape(msg_buf.to_string().trim().to_owned())
      buf.write_string(
        "      <failure message=\"test failed\">\{details}</failure>\n",
      )
      buf.write_string("    </testcase>\n")
    }
  }
  buf.write_string("  </testsuite>\n")
  buf.write_string("</testsuites>\n")
  buf.to_string()
}
