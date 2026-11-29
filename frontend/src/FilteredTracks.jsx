import React from 'react';
import './App.css';
import DeleteFilteredTracks from './DeleteFilteredTracks';





export default class FilteredTracks extends React.Component {

  constructor(props) {
    super(props);

    // 'this' binding
    this.setFilter = this.setFilter.bind(this);

  }

  setFilter(event){
    // console.log("hello from setFilter()")
    // console.log(event.target.attributes.trackid.value)
    const trackId = event.target.attributes.trackid.value
     // {console.log(trackId)}
    this.props.updateFilterFromChild( trackId )
  }

  //  ==================================
  //  And finally, the render
  //  ==================================
  render() {
    var searchResults = this.props.formatedTracks
    var emptyMessage
    if(this.props.parentState.numFilteredResults === 0){
       emptyMessage =
        <ul>
          {"no search results for search term " + this.props.parentState.filter}
        </ul>
    }

    return(
      <div>
        <div className="input" >
          <input id="filterInput"
                 className="input-field"
                 onChange={this.props.debounceInput}
                 value={this.props.parentState.filter}
                 />
          <div className="message">
            {this.props.parentState.status === 'requesting' &&
            <section className='loading-spinner'>
              <div className='ball fade-in-1'></div>
              <div className='ball fade-in-2'></div>
              <div className='ball fade-in-3'></div>
            </section>}
          </div>
        </div>

        <div className="num-filtered-tracks">
          Number Filtered Tracks: {this.props.parentState.numFilteredResults}
          {searchResults.length < this.props.parentState.numFilteredResults &&
            ` (showing first ${searchResults.length})`}
        </div>

        <DeleteFilteredTracks
          filter={this.props.parentState.searchedFilter}
          count={this.props.parentState.numFilteredResults}
          ready={this.props.parentState.status === 'results'}
          onDeleted={this.props.onDeleted}
        />

        <h2>Filtered Tracks:</h2>
        <div className="filtered-tracks">
          <ul>
            {searchResults.map( item =>
              <li key={item.id}
                  trackid={item.id}
                  onClick={this.setFilter}>
                    {item.formattedTitle}
              </li>
            )}
          </ul>
          {this.props.parentState.status === 'results' && emptyMessage}
        </div>
      </div>
    )
  }
}


            // <section className="loading-spinner-container">
            //   <img className="loading-spinner" src="https://media.giphy.com/media/2WjpfxAI5MvC9Nl8U7/giphy.gif"/>
            // </section>
