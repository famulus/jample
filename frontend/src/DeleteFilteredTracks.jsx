import React from 'react';
import axios from 'axios';
import { API } from './api.js';
import './App.css';

// "Delete N tracks" button for the tracks the current search selects. Clicking it turns it into
// an inline "Delete N tracks? Yes / Cancel" step instead of opening a dialog. The server marks
// the tracks deleted (the mp3s stay in the library) and refuses if the search now selects a
// different number of tracks than the user confirmed.
//
// Props:
//   filter    the search the current results came from (not what's being typed)
//   count     how many tracks that search selects
//   ready     false while typing or waiting for results
//   onDeleted called after a delete, so the parent can search again
export default class DeleteFilteredTracks extends React.Component {

  constructor(props) {
    super(props);
    this.state = { step: 'idle', message: '' } // idle | confirming | deleting
    this.ask = this.ask.bind(this);
    this.cancel = this.cancel.bind(this);
    this.confirm = this.confirm.bind(this);
  }

  componentDidUpdate(prevProps) {
    // A new search cancels a pending confirmation: the count it asked about is stale.
    if (this.state.step === 'confirming' &&
        (prevProps.filter !== this.props.filter || prevProps.count !== this.props.count || !this.props.ready)) {
      this.setState({ step: 'idle' })
    }
  }

  blankFilter() {
    const f = (this.props.filter || '').trim()
    return f === '' || f === '*'
  }

  ask() {
    this.setState({ step: 'confirming', message: '' })
  }

  cancel() {
    this.setState({ step: 'idle' })
  }

  confirm() {
    const { filter, count } = this.props
    this.setState({ step: 'deleting' })
    axios.post(`${API}/delete_filtered_tracks`, { filter_text: filter, expected_count: count })
      .then((response) => {
        const n = response.data.deleted_count
        this.setState({ step: 'idle', message: `Deleted ${n} track${n === 1 ? '' : 's'}.` })
        this.props.onDeleted()
      })
      .catch((error) => {
        const message = error.response?.data?.error || 'Delete failed.'
        this.setState({ step: 'idle', message: message })
        this.props.onDeleted() // refresh the count, which may have changed
      })
  }

  render() {
    const { count, ready } = this.props
    const plural = `${count.toLocaleString()} track${count === 1 ? '' : 's'}`
    let content

    if (this.state.step === 'confirming') {
      content =
        <span className="delete-confirm">
          Delete {plural}?{' '}
          <button className="delete-button danger" onClick={this.confirm}>Yes, delete</button>
          <button className="delete-button" onClick={this.cancel} autoFocus>Cancel</button>
        </span>
    } else if (this.state.step === 'deleting') {
      content = <span className="delete-confirm">Deleting {plural}...</span>
    } else {
      const blank = this.blankFilter()
      const disabled = blank || !ready || count === 0
      content =
        <button className="delete-button"
                onClick={this.ask}
                disabled={disabled}
                title={blank ? 'Type a search first: the whole library cannot be deleted at once' : undefined}>
          Delete {blank ? 'tracks' : plural}
        </button>
    }

    return (
      <div className="delete-filtered-tracks">
        {content}
        {this.state.message && <span className="delete-message">{this.state.message}</span>}
      </div>
    )
  }
}
