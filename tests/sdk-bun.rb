require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

job = YAML.load_file('.github/workflows/new-sdk-version.yml').fetch('jobs').fetch('build_and_release')
step = ->(name) { job.fetch('steps').find { |s| s['name'] == name } }
abort 'Unexpected Bun runtime' unless step.call('Set up Bun').dig('with', 'bun-version') == '1.5.0'

def check(script, env, expected)
  # Intercept all package commands so this test cannot publish.
  stubs = <<~BASH
    yarn() { echo "yarn $*"; }
    bun() { echo "bun ${NODE_ENV-} ${DB_TYPE-} $*"; }
    npm() { echo "npm $*"; }
  BASH
  stdout, stderr, status = Open3.capture3(env, 'bash', '-ec', stubs + script)
  abort "Expected #{expected.inspect}, got #{stdout.inspect} #{stderr}" unless status.success? && stdout.chomp == expected
end

Dir.mktmpdir do |dir|
  Dir.chdir(dir) do
    env = {'NODE_ENV' => nil, 'DB_TYPE' => nil, 'USE_BUN' => 'true'}
    docs = step.call('Generate OpenAPI Docs').fetch('run')
    {
      'h3-consensus-services' => "yarn prisma:generate:pglite\nbun SDK_GEN postgresql --env-file=.env bin/openapi.ts",
      'h3-api-gateway' => 'bun   --env-file=.env bin/openapi.ts',
      'h3-upload' => 'bun   --env-file=.env bin/openapi.ts',
      'h3-users' => 'yarn generate:openapi:docs'
    }.each do |repo, expected|
      check(docs, env.merge('GITHUB_REPOSITORY' => "org/#{repo}"), expected)
    end
    legacy = env.merge('USE_BUN' => 'false')
    check(docs, legacy, 'yarn generate:openapi:docs')
    check(step.call('Generate SDK files').fetch('run'), legacy, "yarn install\nyarn build-sdk")

    publish = step.call('Publish SDK').fetch('run')
    hooks = {'prepublishOnly' => 'npm run build-sdk && yarn build-js'}
    File.write('package.json', JSON.generate(scripts: hooks))
    check(publish, env, 'npm publish --ignore-scripts')
    check(publish, legacy, 'npm publish')
    [hooks.merge('prepack' => 'validate'), {'prepublishOnly' => 'custom'}].each do |scripts|
      File.write('package.json', JSON.generate(scripts: scripts))
      check(publish, env, 'npm publish')
    end
  end
end
puts 'SDK runtime and publish tests passed'
