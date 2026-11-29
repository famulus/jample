Rails.application.routes.draw do
  root 'jample#index'

  get 'youtube_dl/:youtube_id' => 'jample#youtube_dl'
  get 'recycle/:track_path' => 'jample#recycle'

  get 'mp3tag/:slice_id/:track_id' => 'jample#mp3tag'

  # Route for recent tracks by Sarah
  get 'get_recent_tracks' => 'jample#get_recent_tracks'

  # Thin Max for Live device (m4l/JampleThin): one GET per button, see M4lController.
  get 'm4l/:command/:voice' => 'm4l#command'

  post 'set_filter/' => 'jample#set_filter'
  post 'delete_filtered_tracks' => 'jample#delete_filtered_tracks'
end
