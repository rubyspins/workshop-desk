# An Action Mailer delivery method for the demo's local mail sink: one .eml file per
# confirmation, written with a rename, so a redelivery replaces the same file.
class FileSinkDelivery
  def initialize(settings)
    @dir = settings.fetch(:location)
  end

  def deliver!(mail)
    FileUtils.mkdir_p(@dir)
    id = mail.header["X-Confirmation-Id"]&.value || mail.message_id
    path = File.join(@dir, "confirmation-#{id}.eml")
    File.binwrite("#{path}.tmp", mail.encoded)
    File.rename("#{path}.tmp", path)
  end
end
