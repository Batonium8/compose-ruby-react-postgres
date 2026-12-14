require 'sinatra'
require 'pg'
require 'json'

set :bind, '0.0.0.0'
set :port, ENV.fetch('PORT', 4567)
set :host_authorization, { permitted_hosts: [] }

def with_db
  conn = PG.connect(
    host: ENV.fetch('DB_HOST', 'db'),
    port: ENV.fetch('DB_PORT', 5432),
    dbname: ENV.fetch('DB_NAME', 'appdb'),
    user: ENV.fetch('DB_USER', 'postgres'),
    password: ENV.fetch('DB_PASSWORD', 'postgres')
  )
  yield conn
ensure
  conn&.close
end

before do
  content_type :json
end

get '/health' do
  { status: 'ok' }.to_json
end

def handle_db_error(err)
  $stderr.puts("DB error: #{err.message}")
  $stderr.flush
  status 503
  { error: err.message }.to_json
end

get '/ping' do
  with_db do |conn|
    conn.exec('INSERT INTO visits DEFAULT VALUES')
    res = conn.exec('SELECT COUNT(*) AS hits, NOW() AS db_time FROM visits').first
    {
      hits: res['hits'].to_i,
      db_time: res['db_time'],
      service: 'ruby-sinatra'
    }.to_json
  end
rescue PG::Error => e
  handle_db_error(e)
end

post '/visits' do
  with_db do |conn|
    res = conn.exec('INSERT INTO visits DEFAULT VALUES RETURNING id, created_at').first
    status 201
    {
      id: res['id'].to_i,
      created_at: res['created_at']
    }.to_json
  end
rescue PG::Error => e
  handle_db_error(e)
end

get '/visits' do
  with_db do |conn|
    rows = conn.exec('SELECT id, created_at FROM visits ORDER BY id DESC').map do |row|
      { id: row['id'].to_i, created_at: row['created_at'] }
    end
    {
      count: rows.length,
      visits: rows
    }.to_json
  end
rescue PG::Error => e
  handle_db_error(e)
end
