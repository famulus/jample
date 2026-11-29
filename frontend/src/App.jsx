import React from 'react';
import './App.css';
import axios from 'axios';
import { API } from './api.js';
import { debounce } from "debounce";
// import LastImported from './LastImported.jsx';  // Last Imported section is commented out below
import DragAndDropWindow from './DragAndDropWindow';
import FilteredTracks from './FilteredTracks';
import YouTubeImport from './YouTubeImport';
import Footer from './Footer';
import truncate from 'truncate';


// Search status, shown by FilteredTracks:
//   start -> typing (debounced 1 s) -> requesting -> results
// Clicking a track skips the debounce and requests straight away.
// On first load the empty search is sent at once, so the list starts with all tracks (and the
// Max device's filter is reset to the whole library, matching what the list shows).
class App extends React.Component {

  constructor( props ){
    super( props );

    // this-binding
    this.formatTracks = this.formatTracks.bind(this);
    this.debounceInput = this.debounceInput.bind(this);
    this.updateFilterFromChild = this.updateFilterFromChild.bind(this);



    this.debounceDone = debounce(this.debounceDone.bind(this),1000);
    this.state = {
      filter: '',
      searchedFilter: '', // the filter the current results came from
      searchResults: [],
      numFilteredResults: 0,
      status: 'start'
    }
  }

  componentDidMount(){
    this.searchAPI()
  }

  componentWillUnmount(){
    this.debounceDone.clear()
  }

  searchAPI(){
    this.setState({status: 'requesting'})
    axios.post(`${API}/set_filter`, {
      filter_text: this.state.filter,
    }).then((response) => {
      this.setState({
        searchResults: response.data.filter_set_tracks,
        searchedFilter: response.data.current_filter,
        numFilteredResults: response.data.current_filter_size,
        status: 'results'
      })
    });
  }

  debounceDone(){
    this.searchAPI()
  }

  debounceInput(e){
    this.setState({filter: e.target.value, status: 'typing'})
    this.debounceDone()
  }

  updateFilterFromChild(e){
    this.debounceDone.clear()
    this.setState({filter: e}, () => this.searchAPI())
  }

  formatTracks(tracks){
    const displayTracks = tracks.map( item  => {
      if ((item.title !== null) && (item.artist !== null)) {
        item.formattedTitle = (item.title + `, ` + item.artist)
      } else {
        item.formattedTitle = (item.path_and_file)
      }
      item.formattedTitle = truncate(item.formattedTitle, 200)
      if (item.bpm !== null && item.bpm !== undefined) {
        item.formattedTitle += ` (${Number(item.bpm)} BPM)`
      }
      return item
    })

    return displayTracks

  }

//  ==================================
//  And finally, the render
//  ==================================
  render() {

    return (
      <div>
        <div className="jampler">

          <h1 className="logo">Jampler</h1>

          <FilteredTracks
            parentState={this.state}
            debounceInput={   (arg)=>{this.debounceInput(arg)}  }
            formatedTracks = {this.formatTracks(this.state.searchResults)}
            updateFilterFromChild={   (arg)=>{this.updateFilterFromChild(arg)}  }
            onDeleted={ () => this.searchAPI() }
           />

          {/* Last Imported section, hidden for now (kept for possible later use).
          <LastImported
            parentState={this.state}
            updateFilterFromChild={   (arg)=>{this.updateFilterFromChild(arg)}  }
           />
          */}

          <YouTubeImport
            parentState={this.state}
          />

          <DragAndDropWindow
            parentState={this.state}
          />


          <Footer />

        </div>
      </div>
    )
  }
}

export default App
