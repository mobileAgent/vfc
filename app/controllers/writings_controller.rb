class WritingsController < ApplicationController

  WRITINGS_PDF_CACHE_TTL = 1.day

  def index
    @writings = Writing.includes(:speaker).sort { |a,b| a.speaker.catalog_name+a.title <=> b.speaker.catalog_name+b.title }
  end
  
  def speaker
    @speaker = Speaker.find(params[:id])
    @writings = @speaker.writings.sort { |a, b| a.title <=> b.title }
    render :index
  end

  def show
    @writing = current_resource
    unless @writing
      redirect_to writings_url, notice: t(:nsf) and return
    end
    
    @speaker = @writing.speaker
    file_path = "#{WRITINGS_PATH}/#{@writing.filename}"
    if File.exists?(file_path)
      if (file_path.index(/\.pdf$/))
        mime_type = "application/pdf"
        xsendfile = (Rails.env == 'production')
        logger.debug "Sending file #{@writing.filename} using mime_type #{mime_type} and sendfile #{xsendfile}"
        # The PDFs are public and the same for everyone, so let Cloudflare
        # (and browsers) keep a copy instead of fetching it from us each
        # time. No session cookie either: Cloudflare won't cache a response
        # that sets one. The HTML articles below stay private, since their
        # layout carries a per-visitor CSRF token.
        expires_in WRITINGS_PDF_CACHE_TTL, public: true
        request.session_options[:skip] = true
        send_file file_path, :type => mime_type, :disposition => 'inline', :x_sendfile => xsendfile
      elsif File.file?(file_path)
        @content = IO.read(file_path)
        @content.gsub!(/^.*<div id="(intro|content)"[^>]*>/m,'')
        @content.gsub!(/<\/div>\s+<div id="footer">.*/m,'')
        render :article
      else
        redirect_to :action => :speaker, :id => @writing.speaker.id
      end
    else
      redirect_to :action => :speaker, :id => @writing.speaker.id, notice: t(:nsf)
    end
    
  end

  protected

  def current_resource
    unless params[:action] == "speaker"
      begin
        @current_resource ||= Writing.find(params[:id]) if params[:id]
      rescue
      end
    end
  end
  
end
