# Worker healthcheck: is this container's Solid Queue alive? (GitHub #29, thecore ADR 0017)
#
# Run by healthcheck-jobs.sh as `bundle exec ruby`, so it needs only the app's pg gem and no Rails
# boot. Healthy (exit 0) when solid_queue_processes holds, for this container's hostname
# (Solid Queue records Socket.gethostname, the container id), a supervisor and at least one worker of
# that supervisor whose heartbeats are recent and whose pids are running here. Anything else, an
# unreachable database included, is unhealthy (exit 1) with one line saying why.
#
# THECORE_JOBS_HEALTHCHECK_MAX_AGE (seconds, default 150) is the oldest heartbeat accepted: Solid
# Queue beats every 60 s (process_heartbeat_interval) and prunes a process after 5 min of silence.
require "pg"
require "socket"
require "uri"

def unhealthy(reason)
  puts "unhealthy: #{reason}"
  exit 1
end

# DATABASE_URL carries Rails-only parameters (?pool=30) that libpq refuses: keep only libpq's own.
def libpq_url(database_url)
  uri = URI.parse(database_url)
  if uri.query
    known = PG::Connection.conndefaults.map { |option| option[:keyword] }
    kept = URI.decode_www_form(uri.query).select { |key, _| known.include?(key) }
    uri.query = kept.empty? ? nil : URI.encode_www_form(kept)
  end
  uri.to_s
end

def running?(pid)
  Process.kill(0, pid)
  true
rescue Errno::ESRCH
  false
rescue Errno::EPERM
  true
end

max_age = Integer(ENV.fetch("THECORE_JOBS_HEALTHCHECK_MAX_AGE", "150"))
hostname = Socket.gethostname
oldest = (Time.now.utc - max_age).strftime("%Y-%m-%d %H:%M:%S.%6N")

begin
  connection = PG.connect(libpq_url(ENV.fetch("DATABASE_URL")), connect_timeout: 2)
  rows = connection.exec_params(<<~SQL, [hostname, oldest]).to_a
    SELECT id, kind, pid, supervisor_id FROM solid_queue_processes
    WHERE hostname = $1 AND last_heartbeat_at >= $2
  SQL
rescue KeyError, PG::Error, URI::Error => e
  unhealthy("cannot read solid_queue_processes (#{e.class}: #{e.message.lines.first&.strip})")
ensure
  connection&.close
end

supervisors = rows.select { |row| row["kind"].start_with?("Supervisor") && running?(Integer(row["pid"])) }
unhealthy("no live Solid Queue supervisor on #{hostname} (heartbeat within #{max_age}s, pid running)") if supervisors.empty?

alive = supervisors.find do |supervisor|
  rows.any? do |row|
    row["kind"] == "Worker" && row["supervisor_id"] == supervisor["id"] && running?(Integer(row["pid"]))
  end
end
unhealthy("supervisor on #{hostname} has no live worker (heartbeat within #{max_age}s, pid running)") unless alive

puts "healthy: supervisor pid #{alive['pid']} on #{hostname}"
