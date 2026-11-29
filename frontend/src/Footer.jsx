import React from 'react';
import './App.css';


// This component contains the cute stripes in the lower right.
// The Jampler logo is rendered at the top of the page in App.jsx.



export default class Footer extends React.Component {
  render() {
    return(

      <footer>

        <section id="lower-right-stripes">
          <div className="stripe-style" id="stripe1"></div>
          <div className="stripe-style" id="stripe2"></div>
          <div className="stripe-style" id="stripe3"></div>
          <div className="stripe-style" id="stripe4"></div>
        </section>

      </footer>

      );

  }
}
