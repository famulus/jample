class JampleController < ApplicationController


  def index
  end


  def mp3tag
    track_id = params[:track_id]
    if track_id.present?
      track = Track.find(track_id.to_s)
    end
    # Is this being used?
    slice_id = params[:slice_id]
    Mp3Info.open("/Volumes/BIG_GUY/jample_slices/slice_#{slice_id}.wav") do |mp3|
      puts mp3.tag.title
      puts mp3.tag.artist
      puts mp3.tag.album
      puts mp3.tag.tracknum
      mp3.tag.title = "track title"
      mp3.tag.artist = "artist name"
    end
  end



  def youtube_dl
    youtube_id = params[:youtube_id]
    file = "#{YOUTUBE_SOURCE_TRACKS}/video_#{youtube_id}.wav"
    yt_video_info = YoutubeDL.download(
      youtube_id ,
      {output: file,
       "extract-audio" => true,
       "audio-quality" => 0,
       "audio-format" => "wav",
     # xattrs: true,
    })
    puts "\n\n"
    puts "PAST DOWNLOAD"
    puts "\n\n"
    track = Track.import_track(file)
    track.title = yt_video_info.information[:track] || yt_video_info.information[:title]
    track.artist = yt_video_info.information[:artist] || yt_video_info.information[:description]
    track.album = yt_video_info.information[:album]
    track.youtube_url = yt_video_info.information[:webpage_url]
    track.youtube_data = yt_video_info.information
    track.save
    currPatch = CurrentPatch.last
    currPatch.subset_search_string = track.id
    currPatch.subset_search_string = '' if params[:filter_text]=="*"
    currPatch.save
    puts "filter set to: #{currPatch.subset_search_string}"
    @current_filter = CurrentPatch.last.subset_search_string
    @current_filter_size = CurrentPatch.get_current_filter_set.size
    render(json: {})
  end


  def recycle
    track_path = params[:track_path]
    # file = "#{YOUTUBE_SOURCE_TRACKS}/video_#{youtube_id}.wav"
    track_path = '/Volumes/BIG_GUY/recycled/keyCode.aif'
    track = Track.import_track(track_path)
    track.title = 'recycled04'
    track.artist = 'facesvases'
    # track.album = yt_video_info.information[:album]
    # track.youtube_url = yt_video_info.information[:webpage_url]
    # track.youtube_data = yt_video_info.information
    track.save
    currPatch = CurrentPatch.last
    currPatch.subset_search_string = track.id
    currPatch.subset_search_string = '' if params[:filter_text]=="*"
    currPatch.save
    puts "filter set to: #{currPatch.subset_search_string}"
    @current_filter = CurrentPatch.last.subset_search_string
    @current_filter_size = CurrentPatch.get_current_filter_set.size
    render(json: {})
  end


  # orders tracks by "most recent", limit 15
  def get_recent_tracks
    tracks = Track.order(created_at: :desc).limit(15)
    
    render(json: tracks)
  end


  # The Filtered Tracks list shows at most this many tracks; current_filter_size is the full count.
  # An empty search matches the whole library (thousands of tracks), so the list is capped and
  # each track is sent with only the fields the list displays.
  FILTER_LIST_LIMIT = 100
  FILTER_LIST_FIELDS = %i[id title artist path_and_file bpm].freeze

  # Sets the search the Max device draws slices from and returns the matching tracks.
  # An empty filter_text (or "*") means every track with enough onsets.
  def set_filter
    currPatch = CurrentPatch.last
    currPatch.subset_search_string = params[:filter_text].to_s
    currPatch.subset_search_string = '' if params[:filter_text]=="*"
    currPatch.save

    filter_set = CurrentPatch.get_current_filter_set
    shown_ids = filter_set.first(FILTER_LIST_LIMIT)
    by_id = Track.where(id: shown_ids).select(*FILTER_LIST_FIELDS).index_by { |t| t.id.to_s }
    filter_set_tracks = shown_ids.filter_map { |id| by_id[id.to_s] }.map { |t| t.as_json(only: FILTER_LIST_FIELDS) }

    render(json: {current_filter: currPatch.subset_search_string, current_filter_size: filter_set.size, filter_set_tracks: filter_set_tracks})
  end


end
