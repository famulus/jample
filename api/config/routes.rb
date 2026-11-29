Rails.application.routes.draw do
  root 'jample#index'

  get 'get_slice/:voice/:track_id/:start_onset_index/:stop_onset_index' => 'jample#get_slice'
  get 'get_slice/:voice/' => 'jample#get_slice'

  get 'voice/:id' => 'jample#voice'

  get 'youtube_dl/:youtube_id' => 'jample#youtube_dl'
  get 'recycle/:track_path' => 'jample#recycle'

  get 'mp3tag/:slice_id/:track_id' => 'jample#mp3tag'

  get 'back_one_audition/:voice/' => 'jample#back_one_audition'
  get 'forward_one_audition/:voice/' => 'jample#forward_one_audition'

  # Route for recent tracks by Sarah
  get 'get_recent_tracks' => 'jample#get_recent_tracks'

  get 'randomize_voice/:id' => 'jample#randomize_voice'

  # Thin Max for Live device (maxJample/JampleThin): one GET per button, see M4lController.
  get 'm4l/:command/:voice' => 'm4l#command'

  post 'set_filter/' => 'jample#set_filter'
end
