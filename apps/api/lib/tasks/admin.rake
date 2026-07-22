namespace :admin do
  desc "Create a platform admin: rake admin:create[email,name] with ADMIN_PASSWORD env (or a third arg, which lands in shell history — avoid in prod)"
  task :create, %i[email name password] => :environment do |_t, args|
    password = ENV["ADMIN_PASSWORD"].presence || args[:password].presence
    if args[:email].blank? || args[:name].blank? || password.blank?
      abort "Usage: ADMIN_PASSWORD=... rake admin:create[email,name]"
    end

    admin = AdminUser.create!(email: args[:email], name: args[:name], password: password)
    puts "Created admin #{admin.email} (#{admin.role})"
  rescue ActiveRecord::RecordInvalid => e
    abort "Failed: #{e.record.errors.full_messages.to_sentence}"
  end
end
