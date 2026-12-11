require 'test_helper'

class AudioMessagesControllerTest < ActionController::TestCase
  
  test "get nonexistent file" do
    get :show, params: { :id => -1 }
    assert_response :redirect
  end

  test "request for a hidden message does not return the file" do
    a = FactoryGirl.create(:audio_message, :publish => false)
    get :show, params: { :id => a.id }
    assert_response :redirect 
  end

  test "request for valid audio message returns data" do
    a = FactoryGirl.create(:audio_message, :filename => "TEST/test.mp3")
    FileUtils.mkdir_p("#{Rails.root.to_s}/public/audio/VFC-GOLD/TEST")
    f = File.open("#{Rails.root.to_s}/public/audio/VFC-GOLD/TEST/test.mp3","w")
    f.puts "this is the test data"
    f.close
    get :show, params: { :id => a.id, :t => AudioGate.token(a.id, "0.0.0.0") }
    # Rails 5 send_file streams lazily — the file is read when the response
    # body is evaluated (assert_response), so it must still exist at that
    # point. Delete only after the assertion reads it.
    assert_response :success
    FileUtils.rm_rf("#{Rails.root.to_s}/public/audio/VFC-GOLD/TEST")
  end
  
  test "request for valid audio message but missing file redirects" do
    a = FactoryGirl.create(:audio_message, :filename => "TEST/invalid.mp3")
    get :show, params: { :id => a.id, :t => AudioGate.token(a.id, "0.0.0.0") }
    assert_redirected_to root_url
  end

  test "respond to an old style request for audio data" do
    s = FactoryGirl.create(:speaker, :last_name => "Jack", :first_name => "Jimmy", :middle_name => nil)
    a = FactoryGirl.create(:audio_message, :filename => "JackJimmy/MyOldStuff.mp3", :speaker => s)
    get :gold, params: { :speaker_name => 'JackJimmy', :filename => 'MyOldStuff', :format => 'mp3' }
    assert_response :redirect
    assert_redirected_to speaker_url(s)
  end
  
  test "respond to an old style request for missing audio data" do
    get :gold, params: { :speaker_name => 'JackJimmy', :filename => 'MyReallyOldStuff', :format => 'mp3' }
    assert_response :redirect
    assert_redirected_to root_path
  end

  test "gold routing" do
    assert_routing "/VFC-GOLD/JackJimmy/MyOldStuff.mp3",
    {:controller => "audio_messages", :action => "gold",
      :speaker_name => "JackJimmy", :filename => "MyOldStuff", :format => "mp3" }
  end

  #test "blocked host request for audio file" do
  #  Rails.cache.delete('blocked_hosts')
  #  b = FactoryGirl.create(:blocked_host)
  #  a = FactoryGirl.create(:audio_message)
  #  request.expects(:remote_ip).at_least_once.returns(b.ip_address)
  #  get :show, :id => a.id
  #  assert Rails.cache.read('blocked_hosts'), "blocked hosts should be cached"
  #  assert_redirected_to root_path
  #end

  test "audio without a token is refused with a short message, not a redirect" do
    a = with_audio_file
    get :show, params: { :id => a.id, :dl => true }
    assert_stale_link_refusal
    remove_audio_file
  end

  test "player error reports from visitors are accepted, not redirected" do
    post :client_diagnostic, params: { :event => "error", :type => "e_url", :ua => "test" }
    assert_response :ok
  end

  test "audio with a token from another network is refused" do
    a = with_audio_file
    @request.env['REMOTE_ADDR'] = '203.0.113.9'
    get :show, params: { :id => a.id, :dl => true, :t => AudioGate.token(a.id, '198.51.100.9') }
    assert_stale_link_refusal
    remove_audio_file
  end

  test "audio with a token for another message is refused" do
    a = with_audio_file
    get :show, params: { :id => a.id, :t => AudioGate.token(a.id + 1, '0.0.0.0') }
    assert_stale_link_refusal
    remove_audio_file
  end

  test "ranged playback with a token is served" do
    a = with_audio_file
    @request.env['HTTP_RANGE'] = 'bytes=0-3'
    get :show, params: { :id => a.id, :t => AudioGate.token(a.id, '0.0.0.0') }
    assert_response 206
    assert_equal 'this', response.body
    remove_audio_file
  end

  test "a player re-requesting one message past the cap is told the limit" do
    a = with_audio_file
    AudioGate.stubs(:message_request_allowance?).returns(false)
    AudioGate.expects(:page_allowance?).never
    @request.env['HTTP_RANGE'] = 'bytes=0-3'
    get :show, params: { :id => a.id, :t => AudioGate.token(a.id, '0.0.0.0') }
    assert_response :too_many_requests
    assert_match(/limit/, response.body)
    remove_audio_file
  end

  test "page link over the per-IP daily limit says so instead of redirecting" do
    a = with_audio_file
    AudioGate.stubs(:page_allowance?).returns(false)
    get :show, params: { :id => a.id, :dl => true, :t => AudioGate.token(a.id, '0.0.0.0') }
    assert_response :too_many_requests
    assert_match(/limit/, response.body)
    remove_audio_file
  end

  test "mobile app downloads without a token" do
    AudioGate.counters.clear
    a = with_audio_file
    @request.env['HTTP_USER_AGENT'] = 'Dart/3.4 (dart:io)'
    get :show, params: { :id => a.id, :dl => true }
    assert_response :success
    remove_audio_file
  end

  test "mobile app over its budget gets a plain error, not a redirect" do
    a = with_audio_file
    AudioGate.stubs(:app_allowance?).returns(false)
    @request.env['HTTP_USER_AGENT'] = 'Dart/3.4 (dart:io)'
    get :show, params: { :id => a.id, :dl => true }
    assert_response :too_many_requests
    remove_audio_file
  end

  test "signed app request is served without a token or the Dart user agent" do
    a = with_audio_file
    AudioGate.stubs(:app_keys).returns(['k'])
    @request.headers['X-VFC-App-Signature'] = app_signature('k', a.id)
    get :show, params: { :id => a.id, :dl => true }
    assert_response :success
    remove_audio_file
  end

  test "signed app request skips the user-agent budget" do
    a = with_audio_file
    AudioGate.stubs(:app_keys).returns(['k'])
    AudioGate.stubs(:app_allowance?).returns(false)
    @request.env['HTTP_USER_AGENT'] = 'Dart/3.10 (dart:io)'
    @request.headers['X-VFC-App-Signature'] = app_signature('k', a.id)
    get :show, params: { :id => a.id, :dl => true }
    assert_response :success
    remove_audio_file
  end

  test "signed app request over the signed budget gets a plain error" do
    a = with_audio_file
    AudioGate.stubs(:app_keys).returns(['k'])
    AudioGate.stubs(:signed_app_allowance?).returns(false)
    @request.headers['X-VFC-App-Signature'] = app_signature('k', a.id)
    get :show, params: { :id => a.id, :dl => true }
    assert_response :too_many_requests
    remove_audio_file
  end

  test "bad app signature falls back to the user-agent allowance" do
    AudioGate.counters.clear
    a = with_audio_file
    AudioGate.stubs(:app_keys).returns(['k'])
    @request.env['HTTP_USER_AGENT'] = 'Dart/3.10 (dart:io)'
    @request.headers['X-VFC-App-Signature'] = app_signature('retired', a.id)
    get :show, params: { :id => a.id, :dl => true }
    assert_response :success
    remove_audio_file
  end

  test "bad app signature without the app user agent is refused" do
    a = with_audio_file
    AudioGate.stubs(:app_keys).returns(['k'])
    @request.headers['X-VFC-App-Signature'] = app_signature('forged', a.id)
    get :show, params: { :id => a.id, :dl => true }
    assert_response :too_many_requests
    remove_audio_file
  end

  test "edit audio message" do
    login(false,true)
    @a = FactoryGirl.create(:audio_message)
    get :edit, params: { :id => @a.id }
    assert_response :success
    assert_not_nil assigns(:audio_message)
  end

  test "update audio message" do
    login(false,true)
    @a = FactoryGirl.create(:audio_message)
    @p = FactoryGirl.create(:place)
    @s = FactoryGirl.create(:speaker)
    @a.title = "A new title"
    @a.subj = "A new subj"
    @a.place_id = @p.id
    @a.speaker_id = @s.id
    post :update, params: { :id => @a.id, :audio_message => @a.attributes }
    assert_response :redirect
    assert_not_nil assigns(:audio_message)
    @newa = AudioMessage.find(@a.id)
    assert_equal "A new title",@newa.title
    assert_equal "A new subj", @newa.subj
    assert_equal @p.id, @newa.place_id
    assert_equal @s.id, @newa.speaker_id
  end
  
  test "update audio message protected attribute fails as editor" do
    login(false,true)
    @a = FactoryGirl.create(:audio_message)
    old_size = @a.filesize
    @a.filesize = old_size * 2
    post :update, params: { :id => @a.id, :audio_message => @a.attributes }
    assert_response :redirect
    assert_not_nil assigns(:audio_message)
    @newa = AudioMessage.find(@a.id)
    assert_equal old_size, @newa.filesize, "Update on protected attribute must fail"
  end
  
  test "update audio message protected attribute succeeds as admin" do
    login(true)
    @a = FactoryGirl.create(:audio_message)
    old_size = @a.filesize
    @a.filesize = old_size * 2
    post :update, params: { :id => @a.id, :audio_message => @a.attributes }
    assert_response :redirect
    assert_not_nil assigns(:audio_message)
    @newa = AudioMessage.find(@a.id)
    assert_equal @a.filesize, @newa.filesize,"Update on protected attribute must succeed"
  end

  test "delete audio message" do
    login(true)
    @a = FactoryGirl.create(:audio_message)
    post :delete, params: { :id => @a.id }
    assert_response :redirect
    assert_match(/#{@a.full_title}/ , flash[:notice])
  end
  
  protected

  def with_audio_file
    FileUtils.mkdir_p("#{Rails.root.to_s}/public/audio/VFC-GOLD/TEST")
    File.write("#{Rails.root.to_s}/public/audio/VFC-GOLD/TEST/test.mp3", "this is the test data\n")
    FactoryGirl.create(:audio_message, :filename => "TEST/test.mp3")
  end

  def remove_audio_file
    FileUtils.rm_rf("#{Rails.root.to_s}/public/audio/VFC-GOLD/TEST")
  end

  def assert_stale_link_refusal
    assert_response :forbidden
    assert_match(/expired/, response.body)
    assert response.body.length < 200, "refusal must stay small"
    assert_no_match(/<a /, response.body)
  end

  def app_signature(key, id, at = Time.now)
    "#{at.to_i}-#{OpenSSL::HMAC.hexdigest('SHA256', key, "#{id}:#{at.to_i}")[0, 32]}"
  end

  def login(admin=false,editor=false)
    @user = FactoryGirl.create(:user, :admin => admin, :audio_message_editor => editor)
    session[:user_id] = @user.id
    session[:user] = @user
  end
  
end
