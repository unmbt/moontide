///|
async fn main {
  let raw_args = @env.args()
  let cli_args : Array[String] = []
  for i in 1..<raw_args.length() {
    cli_args.push(raw_args[i])
  }
  let code = @cli.run_cli(cli_args)
  if code != 0 {
    @env.exit(code)
  }
}
