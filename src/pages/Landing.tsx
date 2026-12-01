import { Link } from 'react-router-dom';
import { SiteHeader } from '../components/SiteHeader';
import { SiteFooter } from '../components/SiteFooter';
import { Reveal } from '../components/Reveal';
import { Hero } from './landing/Hero';
import { HowItWorks } from './landing/HowItWorks';
import { CareerTracks } from './landing/CareerTracks';
import { Audiences } from './landing/Audiences';

export default function Landing() {
  return (
    <>
      <a href="#main" className="sr-only focus:not-sr-only focus:absolute focus:left-3 focus:top-3 focus:z-50 focus:rounded focus:bg-white focus:px-3 focus:py-2">Skip to content</a>
      <SiteHeader />
      <main id="main">
        <Hero />
        <HowItWorks />
        <CareerTracks />
        <Audiences />
        <section className="section-wrap !pt-0">
          <Reveal>
            <div className="final-cta flex flex-col items-start justify-between gap-8 p-8 sm:p-10 lg:flex-row lg:items-center lg:p-14">
              <div className="relative z-10 max-w-2xl">
                <span className="section-kicker !text-[#8ce0d6]">Your next step starts here</span>
                <h2 className="mt-4 font-display text-3xl font-bold leading-tight tracking-tight text-white sm:text-4xl">Make your preparation count for something.</h2>
                <p className="mt-3 max-w-xl text-sm leading-7 text-[#bdd0db]">Create a profile, choose a track, and start building a clearer picture of what you can do.</p>
              </div>
              <Link to="/get-started" className="btn-primary relative z-10 shrink-0 !bg-[#a5eee3] !text-[#092033]">Get started <span aria-hidden="true">↗</span></Link>
            </div>
          </Reveal>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}
